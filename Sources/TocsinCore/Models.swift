import Foundation

/// Une notification Pushover, telle que conservée localement.
public struct Message: Identifiable, Hashable, Codable, Sendable {
    /// Identifiant local (clé SQLite). Négatif pour un message lu dans une archive compressée.
    public var id: Int64 = 0
    /// Identifiant unique du message sur tout le compte Pushover (sert au dédoublonnage).
    public var umid: String
    /// Identifiant du message relatif à l'appareil (sert à l'accusé de téléchargement).
    public var pid: Int64 = 0
    public var title: String = ""
    public var body: String = ""
    public var app: String = ""
    public var aid: String = ""
    public var icon: String = ""
    /// Horodatage Unix (secondes).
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

    public init(umid: String) { self.umid = umid }

    /// Construit un message à partir d'un objet de `messages.json`.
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
    }

    public var displayTitle: String { title.isEmpty ? app : title }
    public var when: Date { Date(timeIntervalSince1970: TimeInterval(date)) }
    public var isCompressed: Bool { id < 0 }
    /// Message d'urgence (priorité 2) pas encore acquitté.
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
        case ...(-2): return "Minimale"
        case -1: return "Basse"
        case 0: return "Normale"
        case 1: return "Haute"
        default: return "Urgence"
        }
    }
}
