import AppKit
import Observation
import SwiftUI
import TocsinCore

enum SidebarItem: Hashable {
    case inbox, unread, starred, emergency, archived, all
    case app(String)
    case compressed(String)
    case compressedAll
}

enum ConnectionState: Equatable {
    case offline
    case connecting
    case connected
    /// Transient failure: another attempt follows.
    case waiting(String)
    /// Permanent stop: user action is required.
    case stopped(String)
    case demo
}

struct DaySection: Identifiable {
    let day: Date
    let items: [Message]
    var id: Date { day }
}

@MainActor @Observable
final class AppState {
    static let shared = AppState()
    static let version = "0.5.0"
    static let listLimit = 3000

    let demo: Bool
    let root: URL
    let store: MessageStore
    let archiver: Archiver
    let api: PushoverAPI
    let icons: IconCache
    let sounds: SoundPlayer
    let attachments: AttachmentStore
    let notifier = Notifier()
    /// Demo only: password of the test image server (the Keychain is never touched in demo mode).
    @ObservationIgnored private var demoImagePassword: String?

    var session: PushoverSession?
    var connection: ConnectionState = .offline
    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            saveSettings()
            // Without the menu bar icon there would be no way back: return to the Dock.
            if !settings.showMenuBarExtra { NSApp?.setActivationPolicy(.regular) }
            if settings.language != oldValue.language {
                applyLanguage()
                notifier.registerCategories()
                reload()
            }
        }
    }

    var sidebar: SidebarItem? = .inbox {
        didSet {
            guard sidebar != oldValue else { return }
            selection = []
            reload()
        }
    }
    var search = "" { didSet { if search != oldValue { reload() } } }
    var selection: Set<Int64> = []

    private(set) var messages: [Message] = []
    private(set) var sections: [DaySection] = []
    private(set) var truncated = false
    private(set) var unreadTotal = 0
    private(set) var counts: [Scope: Int] = [:]
    private(set) var apps: [AppInfo] = []
    private(set) var archives: [ArchiveFile] = []
    private(set) var recent: [Message] = []
    private(set) var pendingAlerts: [Message] = []
    var lastError: String?
    var lastSync: Date?
    var maintenanceReport: String?

    @ObservationIgnored private var compressedCache: [String: [Message]] = [:]
    @ObservationIgnored private var socketTask: Task<Void, Never>?
    @ObservationIgnored private var maintenanceTask: Task<Void, Never>?
    @ObservationIgnored private var isSyncing = false
    @ObservationIgnored private var alertPanel: NSPanel?
    @ObservationIgnored var openMainWindow: (() -> Void)?

    // MARK: Startup

    private init() {
        demo = CommandLine.arguments.contains("--demo")
        let fm = FileManager.default
        if demo {
            root = fm.temporaryDirectory.appendingPathComponent("Tocsin-demo-\(ProcessInfo.processInfo.processIdentifier)")
        } else if let custom = ProcessInfo.processInfo.environment["TOCSIN_HOME"], !custom.isEmpty {
            root = URL(fileURLWithPath: custom)
        } else {
            root = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Tocsin")
        }
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        do {
            store = try MessageStore(path: root.appendingPathComponent("tocsin.sqlite").path)
        } catch {
            fatalError("Cannot open database in \(root.path): \(error.localizedDescription)")
        }
        archiver = Archiver(directory: root.appendingPathComponent("Archives"))
        api = PushoverAPI(userAgent: "Tocsin/\(Self.version) (macOS; unofficial Open Client)")
        icons = IconCache(directory: root.appendingPathComponent("icons"), api: api, enabled: !demo)
        sounds = SoundPlayer(directory: root.appendingPathComponent("sounds"), api: api)
        attachments = AttachmentStore(directory: root.appendingPathComponent("attachments"))
        if let raw = store.setting("settings"), let s = try? JSONDecoder().decode(AppSettings.self, from: Data(raw.utf8)) {
            settings = s
        } else {
            settings = AppSettings()
        }
        applyLanguage()
    }

    /// Applies the language setting: to our own texts now, and to the system-provided ones
    /// (standard menus, panels, date formats) from the next launch.
    private func applyLanguage() {
        if Language(rawValue: settings.language) != nil {
            UserDefaults.standard.set([settings.language], forKey: "AppleLanguages")
        } else {
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        }
        Lang.current = Lang.resolve(settings.language)
    }

    func start() {
        notifier.onAction = { [weak self] action, id in self?.handleNotificationAction(action, id) }
        if demo {
            Demo.seed(store: store, archiver: archiver)
            settings.rules = Demo.rules()
            // TOCSIN_DEMO_BI="address|user|password" points demo mode at a test image server.
            let hook = (ProcessInfo.processInfo.environment["TOCSIN_DEMO_BI"] ?? "").components(separatedBy: "|")
            var source = Demo.imageSource()
            if hook.count == 3 {
                source.baseURL = hook[0]
                source.username = hook[1]
                demoImagePassword = hook[2]
            } else {
                Demo.seedPictures(store: store, attachments: attachments)
            }
            settings.imageSources = [source]
            connection = .demo
        } else if let data = Keychain.load(account: "session"),
                  let s = try? JSONDecoder().decode(PushoverSession.self, from: data) {
            session = s
            notifier.setup()
            connect()
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.connect() }
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let closing = note.object as? NSWindow else { return }
            Task { @MainActor in self?.windowWillClose(closing) }
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didMiniaturizeNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let window = note.object as? NSWindow else { return }
            Task { @MainActor in self?.windowDidMiniaturize(window) }
        }
        reload()
        if demo, Demo.show.hasPrefix("reduce") {
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                let main = NSApp.windows.first { $0.isVisible && AppState.isStandardWindow($0) }
                switch Demo.show {
                case "reduce-close": main?.performClose(nil)
                case "reduce-minimize": main?.miniaturize(nil)
                default: self?.reduceToMenuBar()
                }
                guard Demo.show != "reduce-close" else { return }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                self?.showMainWindow()
            }
        }
        if demo, let sample = messages.first(where: { Demo.show == "image" ? $0.aid == "cam" : $0.html }) { selection = [sample.id] }
        if demo, Demo.show == "alert", var urgent = messages.first(where: { $0.priority >= 2 }) {
            urgent.acked = false
            raiseAlert(urgent, sound: nil, playSound: false)
        }
        maintenanceTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.runMaintenance()
                try? await Task.sleep(nanoseconds: 6 * 3600 * 1_000_000_000)
            }
        }
    }

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            store.setSetting("settings", String(decoding: data, as: UTF8.self))
        }
    }

    // MARK: Session

    var needsLogin: Bool { !demo && session == nil }

    func completeLogin(_ s: PushoverSession) {
        session = s
        if let data = try? JSONEncoder().encode(s), !Keychain.save(data, account: "session") {
            lastError = L("The session could not be saved to the Keychain: you will need to sign in again at next launch.", "La session n'a pas pu être enregistrée dans le Trousseau : il faudra se reconnecter au prochain lancement.")
        }
        notifier.setup()
        connect()
    }

    func logout() {
        socketTask?.cancel()
        socketTask = nil
        Keychain.delete(account: "session")
        session = nil
        connection = .offline
    }

    // MARK: Real-time connection

    func connect() {
        guard session != nil else { return }
        socketTask?.cancel()
        socketTask = Task { [weak self] in await self?.socketLoop() }
    }

    private func stop(_ reason: String) {
        connection = .stopped(reason)
    }

    private func socketLoop() async {
        var backoff: UInt64 = 2
        while !Task.isCancelled, let s = session {
            connection = .connecting
            var socket: URLSessionWebSocketTask?
            do {
                try await sync()
                var request = URLRequest(url: PushoverAPI.webSocketURL)
                request.setValue(api.userAgent, forHTTPHeaderField: "User-Agent")
                let task = URLSession.shared.webSocketTask(with: request)
                socket = task
                task.resume()
                try await task.send(.string("login:\(s.deviceID):\(s.secret)\n"))
                connection = .connected
                listening: while true {
                    switch try await Self.receive(task, timeout: 180) {
                    case "#": backoff = 2
                    case "!": try await sync()
                    case "R": break listening
                    case "E":
                        task.cancel()
                        stop(L("Pushover rejected the session. Sign in again, or re-enable the device on pushover.net.", "Pushover a refusé la session. Reconnectez-vous, ou réactivez l'appareil sur pushover.net."))
                        return
                    case "A":
                        task.cancel()
                        stop(L("This device logged in from another session; this one was closed.", "Cet appareil s'est connecté depuis une autre session ; celle-ci a été fermée."))
                        return
                    default: break
                    }
                }
                task.cancel(with: .goingAway, reason: nil)
                backoff = 1  // reload requested by the server: reconnect quickly
            } catch PushoverError.rejected(_, let messages) {
                socket?.cancel()
                if Task.isCancelled { return }
                stop(messages.isEmpty ? L("Session rejected by Pushover.", "Session refusée par Pushover.") : messages.joined(separator: " · "))
                return
            } catch {
                socket?.cancel()
                if Task.isCancelled { return }
                connection = .waiting(error.localizedDescription)
            }
            try? await Task.sleep(nanoseconds: backoff * 1_000_000_000)
            backoff = min(max(backoff, 2) * 2, 120)
        }
    }

    /// Waits for the next frame. With no frame for `timeout` (the server sends a regular
    /// keep-alive), the connection is considered dead and closed.
    private nonisolated static func receive(_ task: URLSessionWebSocketTask, timeout: TimeInterval) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                switch try await task.receive() {
                case .string(let s): return String(s.prefix(1))
                case .data(let d): return String(decoding: d.prefix(1), as: UTF8.self)
                @unknown default: return ""
                }
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                task.cancel()
                throw PushoverError.transient(L("Connection silent, reconnecting.", "Connexion muette, reconnexion."))
            }
            defer { group.cancelAll() }
            return try await group.next() ?? ""
        }
    }

    // MARK: Sync

    func refresh() {
        guard session != nil else { return }
        if connection == .connected {
            Task { [weak self] in
                do { try await self?.sync() } catch { self?.lastError = error.localizedDescription }
            }
        } else {
            connect()
        }
    }

    /// Downloads pending messages, stores them, then confirms reception to Pushover.
    private func sync() async throws {
        guard let s = session, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        let incoming = try await api.pendingMessages(s)
        lastSync = Date()
        guard !incoming.isEmpty else { return }

        var fresh: [Message] = []
        for m in incoming {
            if let id = try store.insert(m) {
                var copy = m
                copy.id = id
                fresh.append(copy)
            } else if m.priority >= 2, let known = store.message(umid: m.umid), !known.acked {
                if m.acked {
                    // Acknowledged from another device.
                    store.setAcked(umid: m.umid)
                    pendingAlerts.removeAll { $0.umid == m.umid }
                } else {
                    // Reminder for an emergency still not acknowledged.
                    raiseAlert(known, sound: m.sound)
                }
            }
        }
        // The local database is up to date: Pushover may now delete these messages from its servers.
        if let highest = incoming.map(\.pid).max() {
            try await api.deleteMessages(s, upTo: highest)
        }
        for m in fresh { deliver(m) }
        updateAlertPanel()
        reload()
    }

    private func deliver(_ m: Message) {
        let d = AlertEngine.decide(m, settings: settings)
        if d.markRead { store.setRead(true, ids: [m.id]) }
        if d.archive { store.setArchived(true, ids: [m.id]) }
        // Only a message that just arrived is worth a request now; older ones fetch their picture when shown.
        let wantsPicture = imageSource(for: m) != nil && Date().timeIntervalSince1970 - Double(m.date) < 600
        if wantsPicture {
            // The banner waits a few seconds for its picture, never longer.
            let fetch = Task { await self.fetchImage(for: m, attempts: 4) }
            if d.banner {
                Task { [weak self] in
                    let picture = await AppState.first(of: fetch, within: 6)
                    guard let self else { return }
                    self.notifier.post(m, iconFile: self.icons.cachedFile(m.icon), imageFile: picture)
                }
            }
        } else if d.banner {
            notifier.post(m, iconFile: icons.cachedFile(m.icon))
        }
        if d.persistent {
            raiseAlert(m, sound: d.soundName, playSound: d.sound)
        } else if d.sound {
            sounds.play(d.soundName ?? settings.defaultSound)
        }
    }

    // MARK: Pictures (image sources)

    /// The server to ask for this message's picture, when one is configured for its application.
    func imageSource(for m: Message) -> ImageSource? {
        guard BlueIris.camera(in: m) != nil else { return nil }
        let usable = settings.imageSources.filter(\.isUsable)
        return usable.first { $0.aid == m.aid } ?? usable.first { $0.aid.isEmpty }
    }

    private func imagePassword(_ source: ImageSource) -> String {
        if demo { return demoImagePassword ?? "" }
        return Keychain.load(account: source.keychainAccount).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// Fetches the alert picture of a message from its image source and stores it. Returns the file.
    @discardableResult
    func fetchImage(for m: Message, attempts: Int = 1) async -> URL? {
        if let file = attachments.file(m.umid) { return file }
        guard let source = imageSource(for: m), let camera = BlueIris.camera(in: m) else { return nil }
        let password = imagePassword(source)
        let agent = api.userAgent
        let date = m.date
        return await attachments.fetch(umid: m.umid) {
            try await BlueIrisClient(source: source, password: password, userAgent: agent)
                .alertImage(camera: camera, at: date, attempts: attempts)
        }
    }

    private final class Once { var done = false }

    /// The task's value, or nil when it takes longer than `seconds` (the task itself keeps running).
    private static func first(of task: Task<URL?, Never>, within seconds: Double) async -> URL? {
        let once = Once()
        return await withCheckedContinuation { (continuation: CheckedContinuation<URL?, Never>) in
            Task { @MainActor in
                let value = await task.value
                if !once.done { once.done = true; continuation.resume(returning: value) }
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if !once.done { once.done = true; continuation.resume(returning: nil) }
            }
        }
    }

    func hasImagePassword(_ source: ImageSource) -> Bool {
        demo || Keychain.load(account: source.keychainAccount) != nil
    }

    func setImagePassword(_ password: String, for source: ImageSource) {
        guard !demo else { return }
        if !Keychain.save(Data(password.utf8), account: source.keychainAccount) {
            lastError = L("Could not save the password in the Keychain.", "Impossible d'enregistrer le mot de passe dans le Trousseau.")
        }
    }

    func removeImageSource(_ id: UUID) {
        guard let source = settings.imageSources.first(where: { $0.id == id }) else { return }
        if !demo { Keychain.delete(account: source.keychainAccount) }
        settings.imageSources.removeAll { $0.id == id }
    }

    /// Tries to log in to an image source. Returns a sentence for the settings window.
    func testImageSource(_ source: ImageSource) async -> String {
        do {
            let client = try BlueIrisClient(source: source, password: imagePassword(source), userAgent: api.userAgent)
            let (session, name) = try await client.login()
            await client.logout(session)
            return name.isEmpty ? L("Connected.", "Connexion réussie.") : L("Connected to “\(name)”.", "Connexion réussie à « \(name) ».")
        } catch {
            return error.localizedDescription
        }
    }

    func openAttachment(_ m: Message) {
        if let file = attachments.file(m.umid) { NSWorkspace.shared.open(file) }
    }

    func copyAttachment(_ m: Message) {
        guard let image = attachments.image(m.umid) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }

    func revealAttachment(_ m: Message) {
        if let file = attachments.file(m.umid) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
    }

    private func raiseAlert(_ m: Message, sound: String?, playSound: Bool = true) {
        if !pendingAlerts.contains(where: { $0.umid == m.umid }) { pendingAlerts.append(m) }
        if playSound && settings.playSounds { sounds.play(sound ?? settings.defaultSound) }
        updateAlertPanel()
    }

    // MARK: Persistent alerts

    /// Dismisses a persistent alert. For a Pushover emergency, also sends the acknowledgment.
    func dismissAlert(_ m: Message) {
        pendingAlerts.removeAll { $0.umid == m.umid }
        updateAlertPanel()
        if m.id > 0 { setRead(true, ids: [m.id]) }
        guard m.needsAck else { return }
        guard let s = session, let receipt = m.receipt else {
            store.setAcked(umid: m.umid)
            reload()
            return
        }
        Task { [weak self] in
            do {
                try await self?.api.acknowledge(s, receipt: receipt)
                self?.store.setAcked(umid: m.umid)
                self?.reload()
            } catch {
                self?.lastError = L("Could not acknowledge: \(error.localizedDescription)", "Acquittement impossible : \(error.localizedDescription)")
            }
        }
    }

    private func updateAlertPanel() {
        if pendingAlerts.isEmpty {
            alertPanel?.orderOut(nil)
            alertPanel = nil
            return
        }
        if alertPanel == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 240),
                                styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
            panel.title = L("Alert", "Alerte")
            panel.level = .floating
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.contentView = NSHostingView(rootView: AlertPanelView().environment(self))
            panel.center()
            alertPanel = panel
        }
        alertPanel?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: Displayed list

    var title: String {
        switch sidebar ?? .inbox {
        case .inbox: return L("Inbox", "Réception")
        case .unread: return L("Unread", "Non lus")
        case .starred: return L("Starred", "Suivis")
        case .emergency: return L("Emergencies", "Urgences")
        case .archived: return L("Archived", "Archivés")
        case .all: return L("All Messages", "Tous les messages")
        case .app(let aid): return apps.first { $0.aid == aid }?.name ?? "Application"
        case .compressed(let month): return "Archive \(month)"
        case .compressedAll: return L("Compressed Archives", "Archives compressées")
        }
    }

    var showingCompressed: Bool {
        switch sidebar {
        case .compressed, .compressedAll: return true
        default: return false
        }
    }

    private func compressed(_ month: String) -> [Message] {
        if let cached = compressedCache[month] { return cached }
        do {
            let items = try archiver.load(month: month)
            compressedCache[month] = items
            return items
        } catch {
            lastError = L("Archive \(month) is unreadable: \(error.localizedDescription)", "Archive \(month) illisible : \(error.localizedDescription)")
            return []
        }
    }

    private func filterLocally(_ items: [Message]) -> [Message] {
        let terms = search.split(separator: " ").map(String.init)
        guard !terms.isEmpty else { return items }
        return items.filter { m in
            let hay = m.title + "\n" + m.body + "\n" + m.app
            return terms.allSatisfy { hay.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    func reload() {
        refreshCounts()
        var result: [Message]
        var cut = false
        func db(_ scope: Scope, aid: String? = nil) -> [Message] {
            let r = store.fetch(MessageQuery(scope: scope, aid: aid, search: search, limit: Self.listLimit))
            cut = r.count >= Self.listLimit
            return r
        }
        switch sidebar ?? .inbox {
        case .inbox: result = db(.inbox)
        case .unread: result = db(.unread)
        case .starred: result = db(.starred)
        case .emergency: result = db(.emergency)
        case .archived: result = db(.archived)
        case .all: result = db(.all)
        case .app(let aid): result = db(.all, aid: aid)
        case .compressed(let month): result = filterLocally(compressed(month))
        case .compressedAll: result = filterLocally(archives.flatMap { compressed($0.month) })
        }
        truncated = cut
        setMessages(result)
        let visible = Set(result.map(\.id))
        if !selection.isSubset(of: visible) { selection = selection.intersection(visible) }
    }

    private func setMessages(_ items: [Message]) {
        messages = items
        let cal = Calendar.current
        var out: [DaySection] = []
        var day: Date?
        var bucket: [Message] = []
        for m in items {
            let d = cal.startOfDay(for: m.when)
            if d != day {
                if let day, !bucket.isEmpty { out.append(DaySection(day: day, items: bucket)) }
                day = d
                bucket = []
            }
            bucket.append(m)
        }
        if let day, !bucket.isEmpty { out.append(DaySection(day: day, items: bucket)) }
        sections = out
    }

    private func refreshCounts() {
        unreadTotal = store.unreadCount()
        counts = [.inbox: store.count(.inbox), .starred: store.count(.starred), .emergency: store.count(.emergency),
                  .archived: store.count(.archived), .all: store.count(.all)]
        apps = store.apps()
        archives = archiver.list()
        recent = store.fetch(MessageQuery(scope: .inbox, limit: 8))
        NSApp?.dockTile.badgeLabel = unreadTotal > 0 ? String(unreadTotal) : nil
    }

    // MARK: Selection and actions

    var selectedMessages: [Message] { messages.filter { selection.contains($0.id) } }
    /// Selected ids that live in the database (compressed archives are read-only).
    var editableSelection: Set<Int64> { selection.filter { $0 > 0 } }

    private func patch(_ ids: Set<Int64>, _ change: (inout Message) -> Void) {
        var items = messages
        for i in items.indices where ids.contains(items[i].id) { change(&items[i]) }
        setMessages(items)
        refreshCounts()
    }

    func setRead(_ value: Bool, ids: Set<Int64>) {
        let ids = ids.filter { $0 > 0 }
        guard !ids.isEmpty else { return }
        store.setRead(value, ids: Array(ids))
        if value { notifier.remove(ids: Array(ids)) }
        // In-place update: the message does not vanish under the cursor in “Unread”.
        patch(ids) { $0.read = value }
    }

    func toggleRead(ids: Set<Int64>) {
        let targets = messages.filter { ids.contains($0.id) }
        setRead(targets.contains { !$0.read }, ids: ids)
    }

    func toggleStar(ids: Set<Int64>) {
        let ids = ids.filter { $0 > 0 }
        guard !ids.isEmpty else { return }
        let value = messages.contains { ids.contains($0.id) && !$0.starred }
        store.setStarred(value, ids: Array(ids))
        patch(ids) { $0.starred = value }
    }

    /// Reloads the list after a removal, selecting the neighboring message so keyboard triage can continue.
    private func reloadKeepingPosition(removed ids: Set<Int64>) {
        let index = messages.firstIndex { ids.contains($0.id) }
        let single = selection.count == 1 && selection.isSubset(of: ids)
        reload()
        if single, let index, !messages.isEmpty, !messages.contains(where: { ids.contains($0.id) }) {
            selection = [messages[min(index, messages.count - 1)].id]
        }
    }

    func setArchived(_ value: Bool, ids: Set<Int64>) {
        let ids = ids.filter { $0 > 0 }
        guard !ids.isEmpty else { return }
        store.setArchived(value, ids: Array(ids))
        if value { notifier.remove(ids: Array(ids)) }
        reloadKeepingPosition(removed: ids)
    }

    func toggleArchived(ids: Set<Int64>) {
        let targets = messages.filter { ids.contains($0.id) }
        setArchived(targets.contains { !$0.archived }, ids: ids)
    }

    func delete(ids: Set<Int64>) {
        let ids = ids.filter { $0 > 0 }
        guard !ids.isEmpty else { return }
        attachments.remove(umids: ids.compactMap { store.message(id: $0)?.umid })
        store.delete(ids: Array(ids))
        notifier.remove(ids: Array(ids))
        reloadKeepingPosition(removed: ids)
    }

    func markAllRead(aid: String? = nil) {
        store.markAllRead(aid: aid)
        notifier.removeAll()
        reload()
    }

    func toggleMute(aid: String) {
        if let i = settings.mutedApps.firstIndex(of: aid) {
            settings.mutedApps.remove(at: i)
        } else {
            settings.mutedApps.append(aid)
        }
    }

    func snooze(minutes: Int?) {
        settings.snoozeUntil = minutes.map { Date().addingTimeInterval(TimeInterval($0) * 60) }
    }

    func snoozeUntilTomorrowMorning() {
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date())) ?? Date()
        settings.snoozeUntil = cal.date(byAdding: .hour, value: 8, to: tomorrow)
    }

    func reveal(_ id: Int64) {
        guard let m = store.message(id: id) else { return }
        search = ""
        sidebar = m.archived ? .archived : .inbox
        selection = [id]
        showMainWindow()
    }

    func showMainWindow() {
        enterForeground()
        openMainWindow?()
        for window in NSApp.windows where window.isMiniaturized && Self.isStandardWindow(window) {
            window.deminiaturize(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: Reduce to menu bar

    /// Ordinary windows (main, settings), as opposed to panels and the menu bar popover.
    static func isStandardWindow(_ window: NSWindow) -> Bool {
        window.styleMask.contains(.titled) && !(window is NSPanel)
    }

    /// Back in the Dock, with the regular menu bar.
    func enterForeground() {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
    }

    func settleAfterLaunch(atLogin: Bool) {
        let hasWindow = NSApp.windows.contains { $0.isVisible && Self.isStandardWindow($0) }
        if atLogin, settings.reduceToMenuBar, settings.showMenuBarExtra {
            reduceToMenuBar()
        } else if !hasWindow, !Demo.show.hasPrefix("reduce") {
            showMainWindow()
        }
    }

    /// Closes the windows and leaves the Dock: Tocsin keeps running behind its menu bar icon.
    func reduceToMenuBar() {
        if !settings.showMenuBarExtra { settings.showMenuBarExtra = true }
        NSApp.setActivationPolicy(.accessory)
        for window in NSApp.windows where window.isVisible && Self.isStandardWindow(window) { window.close() }
    }

    /// The yellow button (Minimize, ⌘M) would park the window in the Dock: with the option on,
    /// it reduces to the menu bar instead. Closing a minimized window removes its Dock tile.
    private func windowDidMiniaturize(_ window: NSWindow) {
        guard settings.reduceToMenuBar, settings.showMenuBarExtra, Self.isStandardWindow(window) else { return }
        window.close()
    }

    private func windowWillClose(_ closing: NSWindow) {
        guard settings.reduceToMenuBar, settings.showMenuBarExtra, NSApp.activationPolicy() == .regular,
              Self.isStandardWindow(closing) else { return }
        let others = NSApp.windows.filter { $0 !== closing && $0.isVisible && Self.isStandardWindow($0) }
        if others.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }

    private func handleNotificationAction(_ action: String, _ id: Int64) {
        switch action {
        case "read": setRead(true, ids: [id])
        case "archive":
            store.setRead(true, ids: [id])
            setArchived(true, ids: [id])
        case "open":
            setRead(true, ids: [id])
            if let m = store.message(id: id), let link = MessageText.links(in: m).first { open(link.url, of: m) }
        default: reveal(id)
        }
    }

    // MARK: Links

    func open(_ url: URL) {
        let scheme = url.scheme?.lowercased() ?? ""
        if settings.confirmUnusualSchemes && !MessageText.usualSchemes.contains(scheme) {
            let alert = NSAlert()
            alert.messageText = L("Open this link in another application?", "Ouvrir ce lien dans une autre application ?")
            alert.informativeText = L("This link (\(scheme):) is not a web page:\n\n\(url.absoluteString)", "Ce lien (\(scheme):) n'est pas une page web :\n\n\(url.absoluteString)")
            alert.addButton(withTitle: L("Open", "Ouvrir"))
            alert.addButton(withTitle: L("Cancel", "Annuler"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = !settings.openLinksInBackground
        NSWorkspace.shared.open(url, configuration: config) { [weak self] _, error in
            guard let error else { return }
            Task { @MainActor in self?.lastError = L("Could not open link: \(error.localizedDescription)", "Lien impossible à ouvrir : \(error.localizedDescription)") }
        }
    }

    /// Opens a link of a message. A Blue Iris link only leads to the camera's latest recording:
    /// when the message has an image server, the recording of its own alert is opened instead,
    /// in the server's web interface.
    func open(_ url: URL, of m: Message?) {
        guard let m, url.scheme?.lowercased() == "blueiris", !demo,
              let source = imageSource(for: m), let camera = BlueIris.camera(in: m) else { return open(url) }
        let password = imagePassword(source)
        let agent = api.userAgent
        let date = m.date
        Task { @MainActor in
            do {
                let record = try await BlueIrisClient(source: source, password: password, userAgent: agent)
                    .alertRecord(camera: camera, at: date)
                guard let event = BlueIris.eventURL(base: source.baseURL, path: record) else { throw BlueIrisError.noAlert }
                open(event)
            } catch {
                lastError = L("Recording of this alert not found (\(error.localizedDescription)); opening the camera instead.",
                              "Enregistrement de cette alerte introuvable (\(error.localizedDescription)) ; ouverture de la caméra.")
                open(url)
            }
        }
    }

    func openFirstLink(ids: Set<Int64>) {
        guard let m = messages.first(where: { ids.contains($0.id) }), let link = MessageText.links(in: m).first else { return }
        open(link.url, of: m)
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: Export and archiving

    func export(_ items: [Message], format: ExportFormat) {
        guard !items.isEmpty else { return }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd"
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "notifications-\(stamp.string(from: Date())).\(format.fileExtension)"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Exporter.export(items, format: format).write(to: url, options: .atomic)
        } catch {
            lastError = L("Export failed: \(error.localizedDescription)", "Export impossible : \(error.localizedDescription)")
        }
    }

    /// Automatic archiving, then compression of old messages, according to the settings.
    @discardableResult
    func runMaintenance() -> String {
        var archivedCount = 0
        var compressedCount = 0
        let now = Date()
        if settings.autoArchiveDays > 0 {
            archivedCount = store.autoArchive(before: now.addingTimeInterval(-Double(settings.autoArchiveDays) * 86400),
                                              onlyRead: settings.autoArchiveOnlyRead)
        }
        if settings.compressAfterDays > 0 {
            do {
                compressedCount = try archiver.compressOld(
                    from: store, before: now.addingTimeInterval(-Double(settings.compressAfterDays) * 86400))
            } catch {
                lastError = L("Compression failed: \(error.localizedDescription)", "Compression impossible : \(error.localizedDescription)")
            }
        }
        if archivedCount > 0 || compressedCount > 0 {
            compressedCache = [:]
            reload()
        }
        let report = L("\(archivedCount) message(s) archived, \(compressedCount) compressed.", "\(archivedCount) message(s) archivé(s), \(compressedCount) compressé(s).")
        maintenanceReport = report
        return report
    }

    func restoreArchive(_ month: String) {
        do {
            try archiver.restore(month: month, into: store)
            compressedCache = [:]
            sidebar = .archived
            reload()
        } catch {
            lastError = L("Restore failed: \(error.localizedDescription)", "Restauration impossible : \(error.localizedDescription)")
        }
    }

    var databaseSize: Int64 {
        ["", "-wal"].reduce(0) { total, suffix in
            let attrs = try? FileManager.default.attributesOfItem(atPath: store.path + suffix)
            return total + ((attrs?[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }
}
