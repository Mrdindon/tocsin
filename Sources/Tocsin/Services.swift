import AppKit
import Observation
import TocsinCore
import UserNotifications

private func safeName(_ s: String) -> String {
    String(s.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" })
}

/// Notification Center banners.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var onAction: ((String, Int64) -> Void)?
    private var ready = false

    /// Notification Center requires a real application bundle (.app): unavailable with `swift run`.
    private var available: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app")
    }

    func setup() {
        guard available, !ready else { return }
        ready = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .badge]) { _, _ in }
        registerCategories()
    }

    /// Action titles follow the interface language: call again when it changes.
    func registerCategories() {
        guard ready else { return }
        let center = UNUserNotificationCenter.current()
        let read = UNNotificationAction(identifier: "read", title: L("Mark as Read", "Marquer comme lu"))
        let archive = UNNotificationAction(identifier: "archive", title: L("Archive", "Archiver"))
        let open = UNNotificationAction(identifier: "open", title: L("Open Link", "Ouvrir le lien"))
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "message", actions: [read, archive], intentIdentifiers: []),
            UNNotificationCategory(identifier: "message-link", actions: [open, read, archive], intentIdentifiers: []),
        ])
    }

    func post(_ m: Message, iconFile: URL?) {
        guard ready else { return }
        let content = UNMutableNotificationContent()
        content.title = m.displayTitle
        if !m.title.isEmpty { content.subtitle = m.app }
        content.body = MessageText.plainText(m)
        content.threadIdentifier = m.aid
        content.userInfo = ["mid": NSNumber(value: m.id)]
        content.categoryIdentifier = MessageText.links(in: m).isEmpty ? "message" : "message-link"
        // The system moves the attachment: give it a copy of the icon.
        if let iconFile {
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("tocsin-\(UUID().uuidString).png")
            if (try? FileManager.default.copyItem(at: iconFile, to: copy)) != nil,
               let attachment = try? UNNotificationAttachment(identifier: "icon", url: copy) {
                content.attachments = [attachment]
            }
        }
        // The sound is played by the app (Pushover sounds), not by the system.
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "m-\(m.id)", content: content, trigger: nil))
    }

    func remove(ids: [Int64]) {
        guard ready else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids.map { "m-\($0)" })
    }

    func removeAll() {
        guard ready else { return }
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = (response.notification.request.content.userInfo["mid"] as? NSNumber)?.int64Value
        let action = response.actionIdentifier
        if let id, action != UNNotificationDismissActionIdentifier {
            DispatchQueue.main.async { self.onAction?(action, id) }
        }
        completionHandler()
    }
}

/// Plays Pushover sounds (downloaded once, then kept on disk).
@MainActor
final class SoundPlayer {
    private let directory: URL
    private let api: PushoverAPI
    private var current: NSSound?

    init(directory: URL, api: PushoverAPI) {
        self.directory = directory
        self.api = api
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func play(_ name: String) {
        let safe = safeName(name)
        guard !safe.isEmpty, safe != "none", let remote = PushoverAPI.soundURL(safe) else {
            if safe != "none" { fallback() }
            return
        }
        let file = directory.appendingPathComponent(safe + ".mp3")
        if FileManager.default.fileExists(atPath: file.path) {
            start(file)
            return
        }
        Task {
            do {
                try (try await api.download(remote)).write(to: file, options: .atomic)
                start(file)
            } catch {
                fallback()  // custom sound not found, or network down
            }
        }
    }

    private func start(_ file: URL) {
        guard let sound = NSSound(contentsOf: file, byReference: true) else { return fallback() }
        current?.stop()
        current = sound
        sound.play()
    }

    private func fallback() {
        NSSound(named: "Glass")?.play()
    }
}

/// Pushover application icons (downloaded once, then kept on disk).
@MainActor @Observable
final class IconCache {
    private var images: [String: NSImage] = [:]
    @ObservationIgnored private var requested = Set<String>()
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let api: PushoverAPI
    @ObservationIgnored private let enabled: Bool

    init(directory: URL, api: PushoverAPI, enabled: Bool) {
        self.directory = directory
        self.api = api
        self.enabled = enabled
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func file(_ icon: String) -> URL? {
        let safe = safeName(icon)
        return safe.isEmpty ? nil : directory.appendingPathComponent(safe + ".png")
    }

    func cachedFile(_ icon: String) -> URL? {
        guard let f = file(icon), FileManager.default.fileExists(atPath: f.path) else {
            request(icon)
            return nil
        }
        return f
    }

    func image(_ icon: String) -> NSImage? {
        if let image = images[icon] { return image }
        request(icon)
        return nil
    }

    private func request(_ icon: String) {
        guard enabled, let file = file(icon), requested.insert(icon).inserted else { return }
        Task {
            if let image = NSImage(contentsOf: file) {
                images[icon] = image
                return
            }
            guard let remote = PushoverAPI.iconURL(safeName(icon)), let data = try? await api.download(remote),
                  let image = NSImage(data: data) else { return }
            try? data.write(to: file, options: .atomic)
            images[icon] = image
        }
    }
}
