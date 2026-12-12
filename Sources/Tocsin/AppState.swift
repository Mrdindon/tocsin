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
    static let version = "0.3.1"
    static let listLimit = 3000

    let demo: Bool
    let root: URL
    let store: MessageStore
    let archiver: Archiver
    let api: PushoverAPI
    let icons: IconCache
    let sounds: SoundPlayer
    let notifier = Notifier()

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
        if demo, let sample = messages.first(where: { $0.html }) { selection = [sample.id] }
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
        if d.banner { notifier.post(m, iconFile: icons.cachedFile(m.icon)) }
        if d.persistent {
            raiseAlert(m, sound: d.soundName, playSound: d.sound)
        } else if d.sound {
            sounds.play(d.soundName ?? settings.defaultSound)
        }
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
            if let m = store.message(id: id), let link = MessageText.links(in: m).first { open(link.url) }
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

    func openFirstLink(ids: Set<Int64>) {
        guard let m = messages.first(where: { ids.contains($0.id) }), let link = MessageText.links(in: m).first else { return }
        open(link.url)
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
