import Foundation

/// Local notification database (SQLite).
public final class MessageStore {
    private let db: SQLiteDB
    public let path: String

    private static let columns =
        "id, umid, pid, title, body, app, aid, icon, date, priority, sound, url, url_title, acked, receipt, html, read, starred, archived"

    public init(path: String) throws {
        self.path = path
        db = try SQLiteDB(path: path)
        try db.exec("""
            CREATE TABLE IF NOT EXISTS messages(
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                umid TEXT NOT NULL UNIQUE,
                pid INTEGER NOT NULL DEFAULT 0,
                title TEXT NOT NULL DEFAULT '',
                body TEXT NOT NULL DEFAULT '',
                app TEXT NOT NULL DEFAULT '',
                aid TEXT NOT NULL DEFAULT '',
                icon TEXT NOT NULL DEFAULT '',
                date INTEGER NOT NULL,
                priority INTEGER NOT NULL DEFAULT 0,
                sound TEXT, url TEXT, url_title TEXT,
                acked INTEGER NOT NULL DEFAULT 0,
                receipt TEXT,
                html INTEGER NOT NULL DEFAULT 0,
                read INTEGER NOT NULL DEFAULT 0,
                starred INTEGER NOT NULL DEFAULT 0,
                archived INTEGER NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS messages_date ON messages(date DESC);
            CREATE INDEX IF NOT EXISTS messages_aid ON messages(aid);
            CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY, value TEXT NOT NULL);
            """)
        // Databases created before 0.3.1 have no `raw` column.
        let columns = try db.query("PRAGMA table_info(messages)", [], { $0.text(1) })
        if !columns.contains("raw") { try db.exec("ALTER TABLE messages ADD COLUMN raw TEXT") }
    }

    private static func read(_ r: Row) -> Message {
        var m = Message(umid: r.text(1))
        m.id = r.int(0)
        m.pid = r.int(2)
        m.title = r.text(3)
        m.body = r.text(4)
        m.app = r.text(5)
        m.aid = r.text(6)
        m.icon = r.text(7)
        m.date = r.int(8)
        m.priority = Int(r.int(9))
        m.sound = r.optText(10)
        m.url = r.optText(11)
        m.urlTitle = r.optText(12)
        m.acked = r.bool(13)
        m.receipt = r.optText(14)
        m.html = r.bool(15)
        m.read = r.bool(16)
        m.starred = r.bool(17)
        m.archived = r.bool(18)
        return m
    }

    /// Inserts a message. Returns its local id, or `nil` if it already existed (same `umid`).
    @discardableResult
    public func insert(_ m: Message) throws -> Int64? {
        let n = try db.run("""
            INSERT OR IGNORE INTO messages(umid, pid, title, body, app, aid, icon, date, priority, sound, url, url_title,
                                           acked, receipt, html, read, starred, archived, raw)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            """,
            [.text(m.umid), .int(m.pid), .text(m.title), .text(m.body), .text(m.app), .text(m.aid), .text(m.icon),
             .int(m.date), .int(Int64(m.priority)), .opt(m.sound), .opt(m.url), .opt(m.urlTitle),
             .bool(m.acked), .opt(m.receipt), .bool(m.html), .bool(m.read), .bool(m.starred), .bool(m.archived),
             .opt(m.rawJSON)])
        return n == 1 ? db.lastInsertID : nil
    }

    public func message(umid: String) -> Message? {
        (try? db.query("SELECT \(Self.columns) FROM messages WHERE umid = ?", [.text(umid)], Self.read))?.first
    }

    /// The message as the API sent it, when it was received by version 0.3.1 or later.
    public func rawJSON(id: Int64) -> String? {
        (try? db.query("SELECT raw FROM messages WHERE id = ?", [.int(id)], { $0.optText(0) }))?.first ?? nil
    }

    public func message(id: Int64) -> Message? {
        (try? db.query("SELECT \(Self.columns) FROM messages WHERE id = ?", [.int(id)], Self.read))?.first
    }

    public func fetch(_ q: MessageQuery) -> [Message] {
        var conds: [String] = []
        var params: [DBValue] = []
        switch q.scope {
        case .inbox: conds.append("archived = 0")
        case .unread: conds.append("read = 0")
        case .starred: conds.append("starred = 1")
        case .emergency: conds.append("priority >= 2")
        case .archived: conds.append("archived = 1")
        case .all: break
        }
        if let aid = q.aid {
            conds.append("aid = ?")
            params.append(.text(aid))
        }
        for term in q.search.split(whereSeparator: { $0 == " " }) {
            conds.append("(title LIKE ? ESCAPE '\\' OR body LIKE ? ESCAPE '\\' OR app LIKE ? ESCAPE '\\')")
            let p = DBValue.text("%" + Self.escapeLike(String(term)) + "%")
            params += [p, p, p]
        }
        let whereSQL = conds.isEmpty ? "" : "WHERE " + conds.joined(separator: " AND ")
        params.append(.int(Int64(q.limit)))
        return (try? db.query(
            "SELECT \(Self.columns) FROM messages \(whereSQL) ORDER BY date DESC, id DESC LIMIT ?", params, Self.read)) ?? []
    }

    static func escapeLike(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    // MARK: Updates

    private func update(_ set: String, ids: [Int64]) {
        let ids = ids.filter { $0 > 0 }
        var i = 0
        while i < ids.count {
            let chunk = Array(ids[i..<min(i + 400, ids.count)])
            let marks = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            _ = try? db.run("\(set) WHERE id IN (\(marks))", chunk.map { .int($0) })
            i += 400
        }
    }

    public func setRead(_ v: Bool, ids: [Int64]) { update("UPDATE messages SET read = \(v ? 1 : 0)", ids: ids) }
    public func setStarred(_ v: Bool, ids: [Int64]) { update("UPDATE messages SET starred = \(v ? 1 : 0)", ids: ids) }
    public func setArchived(_ v: Bool, ids: [Int64]) { update("UPDATE messages SET archived = \(v ? 1 : 0)", ids: ids) }
    public func delete(ids: [Int64]) { update("DELETE FROM messages", ids: ids) }

    public func setAcked(umid: String) {
        _ = try? db.run("UPDATE messages SET acked = 1 WHERE umid = ?", [.text(umid)])
    }

    public func markAllRead(aid: String? = nil) {
        if let aid {
            _ = try? db.run("UPDATE messages SET read = 1 WHERE read = 0 AND aid = ?", [.text(aid)])
        } else {
            _ = try? db.run("UPDATE messages SET read = 1 WHERE read = 0")
        }
    }

    // MARK: Counters

    public func unreadCount() -> Int {
        Int((try? db.query("SELECT COUNT(*) FROM messages WHERE read = 0", [], { $0.int(0) }))?.first ?? 0)
    }

    public func totalCount() -> Int {
        Int((try? db.query("SELECT COUNT(*) FROM messages", [], { $0.int(0) }))?.first ?? 0)
    }

    public func count(_ scope: Scope) -> Int {
        let cond: String
        switch scope {
        case .inbox: cond = "archived = 0"
        case .unread: cond = "read = 0"
        case .starred: cond = "starred = 1"
        case .emergency: cond = "priority >= 2"
        case .archived: cond = "archived = 1"
        case .all: cond = "1"
        }
        return Int((try? db.query("SELECT COUNT(*) FROM messages WHERE \(cond)", [], { $0.int(0) }))?.first ?? 0)
    }

    /// Known applications. Name and icon come from the most recent message (bare columns + MAX).
    public func apps() -> [AppInfo] {
        (try? db.query("""
            SELECT aid, app, icon, COUNT(*), SUM(read = 0), MAX(date) FROM messages
            GROUP BY aid ORDER BY app COLLATE NOCASE
            """, [], { r in
                AppInfo(aid: r.text(0), name: r.text(1), icon: r.text(2), total: Int(r.int(3)), unread: Int(r.int(4)))
            })) ?? []
    }

    // MARK: Settings

    public func setting(_ key: String) -> String? {
        (try? db.query("SELECT value FROM settings WHERE key = ?", [.text(key)], { $0.text(0) }))?.first
    }

    public func setSetting(_ key: String, _ value: String) {
        _ = try? db.run("INSERT INTO settings(key, value) VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                        [.text(key), .text(value)])
    }

    // MARK: Archiving

    /// Archives inbox messages older than `before`. Starred messages and unacknowledged
    /// emergencies are never archived automatically.
    @discardableResult
    public func autoArchive(before: Date, onlyRead: Bool) -> Int {
        let sql = """
            UPDATE messages SET archived = 1
            WHERE archived = 0 AND starred = 0 AND date < ? AND NOT (priority >= 2 AND acked = 0)
            \(onlyRead ? "AND read = 1" : "")
            """
        return (try? db.run(sql, [.int(Int64(before.timeIntervalSince1970))])) ?? 0
    }

    /// Archived, unstarred messages older than `before`: candidates for compression.
    public func compressionCandidates(before: Date) -> [Message] {
        (try? db.query("""
            SELECT \(Self.columns) FROM messages WHERE archived = 1 AND starred = 0 AND date < ? ORDER BY date
            """, [.int(Int64(before.timeIntervalSince1970))], Self.read)) ?? []
    }

    public func vacuum() { try? db.exec("VACUUM") }
}
