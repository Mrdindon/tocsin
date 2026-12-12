import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public struct DBError: Error, LocalizedError {
    public let message: String
    public var errorDescription: String? { "SQLite : \(message)" }
}

public enum DBValue {
    case int(Int64)
    case text(String)
    case null

    static func opt(_ s: String?) -> DBValue { s.map { .text($0) } ?? .null }
    static func bool(_ b: Bool) -> DBValue { .int(b ? 1 : 0) }
}

public struct Row {
    let stmt: OpaquePointer
    public func int(_ i: Int32) -> Int64 { sqlite3_column_int64(stmt, i) }
    public func bool(_ i: Int32) -> Bool { sqlite3_column_int64(stmt, i) != 0 }
    public func text(_ i: Int32) -> String { optText(i) ?? "" }
    public func optText(_ i: Int32) -> String? {
        guard sqlite3_column_type(stmt, i) != SQLITE_NULL, let c = sqlite3_column_text(stmt, i) else { return nil }
        return String(cString: c)
    }
}

/// Enveloppe minimale autour de la bibliothèque SQLite du système.
public final class SQLiteDB {
    private var handle: OpaquePointer?

    public init(path: String) throws {
        if sqlite3_open(path, &handle) != SQLITE_OK {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "ouverture impossible"
            sqlite3_close(handle)
            throw DBError(message: msg)
        }
        sqlite3_busy_timeout(handle, 3000)
        try exec("PRAGMA journal_mode=WAL")
    }

    deinit { sqlite3_close(handle) }

    private var lastError: DBError { DBError(message: String(cString: sqlite3_errmsg(handle))) }

    public func exec(_ sql: String) throws {
        if sqlite3_exec(handle, sql, nil, nil, nil) != SQLITE_OK { throw lastError }
    }

    private func prepare(_ sql: String, _ params: [DBValue]) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw lastError }
        for (i, p) in params.enumerated() {
            let idx = Int32(i + 1)
            switch p {
            case .int(let v): sqlite3_bind_int64(stmt, idx, v)
            case .text(let s): sqlite3_bind_text(stmt, idx, s, -1, SQLITE_TRANSIENT)
            case .null: sqlite3_bind_null(stmt, idx)
            }
        }
        return stmt
    }

    /// Exécute une requête d'écriture ; renvoie le nombre de lignes touchées.
    @discardableResult
    public func run(_ sql: String, _ params: [DBValue] = []) throws -> Int {
        let stmt = try prepare(sql, params)
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw lastError }
        return Int(sqlite3_changes(handle))
    }

    public func query<T>(_ sql: String, _ params: [DBValue] = [], _ map: (Row) -> T) throws -> [T] {
        let stmt = try prepare(sql, params)
        defer { sqlite3_finalize(stmt) }
        var out: [T] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW { out.append(map(Row(stmt: stmt))) }
            else if rc == SQLITE_DONE { break }
            else { throw lastError }
        }
        return out
    }

    public var lastInsertID: Int64 { sqlite3_last_insert_rowid(handle) }
}
