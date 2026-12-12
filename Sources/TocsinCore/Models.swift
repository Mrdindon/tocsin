import Foundation

/// A Pushover notification, as stored locally.
public struct Message: Identifiable, Hashable, Codable, Sendable {
    /// Local id (SQLite key). Negative for a message read from a compressed archive.
    public var id: Int64 = 0
    /// Unique id of the message across the whole Pushover account (used for de-duplication).
    public var umid: String
    /// Id of the message relative to the device (used to confirm the download).
    public var pid: Int64 = 0
    public var title: String = ""
    public var body: String = ""
    public var app: String = ""
    public var aid: String = ""
    public var icon: String = ""
    /// Unix timestamp (seconds).
    public var date: Int64 = 0
    public var queuedDate: Int64? = nil
    public var priority: Int = 0
    public var sound: String? = nil
    public var url: String? = nil
    public var urlTitle: String? = nil
    public var acked: Bool = false
    public var receipt: String? = nil
    public var html: Bool = false
    public var read: Bool = false
    public var starred: Bool = false
    public var archived: Bool = false
    /// The message exactly as the API sent it (JSON), kept in the database only: lets undocumented
    /// fields be inspected later. Not part of archives or exports.
    public var rawJSON: String? = nil

    private enum CodingKeys: String, CodingKey {
        case id, umid, pid, title, body, app, aid, icon, date, queuedDate, priority, sound, url, urlTitle
        case acked, receipt, html, read, starred, archived
    }

    public init(umid: String) { self.umid = umid }

    /// Builds a message from one object of `messages.json`.
    public init?(json: [String: Any]) {
        func str(_ k: String) -> String? {
            if let s = json[k] as? String { return s }
            if let n = json[k] as? NSNumber { return n.stringValue }
            return nil
        }
        func int(_ k: String) -> Int64? {
            if let n = json[k] as? NSNumber { return n.int64Value }
            if let s = json[k] as? String { return Int64(s) }
            return nil
        }
        guard let pidText = str("id_str") ?? str("id"), let pid = Int64(pidText) else { return nil }
        self.umid = str("umid_str") ?? str("umid") ?? pidText
        self.pid = pid
        self.title = str("title") ?? ""
        self.body = str("message") ?? ""
        self.app = str("app") ?? ""
        self.aid = str("aid_str") ?? str("aid") ?? ""
        self.icon = str("icon") ?? ""
        self.date = int("date") ?? Int64(Date().timeIntervalSince1970)
        self.queuedDate = int("queued_date")
        self.priority = Int(int("priority") ?? 0)
        self.sound = str("sound").flatMap { $0.isEmpty ? nil : $0 }
        self.url = str("url").flatMap { $0.isEmpty ? nil : $0 }
        self.urlTitle = str("url_title").flatMap { $0.isEmpty ? nil : $0 }
        self.acked = (int("acked") ?? 0) == 1
        self.receipt = str("receipt").flatMap { $0.isEmpty ? nil : $0 }
        self.html = (int("html") ?? 0) == 1
        if let data = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .withoutEscapingSlashes]) {
            self.rawJSON = String(decoding: data, as: UTF8.self)
        }
    }

    public var displayTitle: String { title.isEmpty ? app : title }
    public var when: Date { Date(timeIntervalSince1970: TimeInterval(date)) }
    public var isCompressed: Bool { id < 0 }
    /// Emergency message (priority 2) not acknowledged yet.
    public var needsAck: Bool { priority >= 2 && !acked }
}

public struct AppInfo: Identifiable, Hashable, Sendable {
    public var aid: String
    public var name: String
    public var icon: String
    public var total: Int
    public var unread: Int
    public var id: String { aid }
}

public enum Scope: Hashable, Sendable {
    case inbox, unread, starred, emergency, archived, all
}

public struct MessageQuery: Sendable {
    public var scope: Scope
    public var aid: String?
    public var search: String
    public var limit: Int
    public init(scope: Scope = .inbox, aid: String? = nil, search: String = "", limit: Int = 3000) {
        self.scope = scope
        self.aid = aid
        self.search = search
        self.limit = limit
    }
}

public enum Priority {
    public static func label(_ p: Int) -> String {
        switch p {
        case ...(-2): return L("Lowest", "Minimale")
        case -1: return L("Low", "Basse")
        case 0: return L("Normal", "Normale")
        case 1: return L("High", "Haute")
        default: return L("Emergency", "Urgence")
        }
    }
}
