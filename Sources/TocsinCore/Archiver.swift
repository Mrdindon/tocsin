import Foundation

public struct ArchiveFile: Identifiable, Hashable, Sendable {
    /// Mois au format `AAAA-MM`.
    public var month: String
    public var url: URL
    public var size: Int64
    public var id: String { month }
}

/// Archives compressées : un fichier `AAAA-MM.jsonl.gz` par mois (une notification JSON par ligne).
public final class Archiver {
    public let directory: URL
    private let suffix = ".jsonl.gz"

    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public static func monthKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    private func fileURL(_ month: String) -> URL { directory.appendingPathComponent(month + suffix) }

    public func list() -> [ArchiveFile] {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return items.compactMap { url -> ArchiveFile? in
            let name = url.lastPathComponent
            guard name.hasSuffix(suffix) else { return nil }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return ArchiveFile(month: String(name.dropLast(suffix.count)), url: url, size: Int64(size))
        }.sorted { $0.month > $1.month }
    }

    public var totalSize: Int64 { list().reduce(0) { $0 + $1.size } }

    /// Identifiant local stable et négatif, dérivé du `umid` (FNV-1a), pour les messages hors base.
    static func syntheticID(_ umid: String) -> Int64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in umid.utf8 {
            h ^= UInt64(b)
            h = h &* 0x100000001b3
        }
        return -Int64(h >> 2) - 1
    }

    /// Lit un mois d'archive. Les messages reviennent du plus récent au plus ancien.
    public func load(month: String) throws -> [Message] {
        let url = fileURL(month)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let raw = try Gzip.decompress(try Data(contentsOf: url))
        let decoder = JSONDecoder()
        var out: [Message] = []
        for line in raw.split(separator: UInt8(ascii: "\n")) where !line.isEmpty {
            guard var m = try? decoder.decode(Message.self, from: Data(line)) else { continue }
            m.id = Self.syntheticID(m.umid)
            m.archived = true
            out.append(m)
        }
        return out.sorted { ($0.date, $0.umid) > ($1.date, $1.umid) }
    }

    /// Réécrit un mois d'archive de façon atomique.
    public func write(month: String, messages: [Message]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var raw = Data()
        for m in messages.sorted(by: { ($0.date, $0.umid) < ($1.date, $1.umid) }) {
            var copy = m
            copy.id = 0
            copy.queuedDate = nil
            raw.append(try encoder.encode(copy))
            raw.append(UInt8(ascii: "\n"))
        }
        try Gzip.compress(raw).write(to: fileURL(month), options: .atomic)
    }

    /// Ajoute des messages aux archives mensuelles (fusion sans doublon). Renvoie le nombre ajouté par mois.
    @discardableResult
    public func append(_ messages: [Message], calendar: Calendar = .current) throws -> [String: Int] {
        var added: [String: Int] = [:]
        let groups = Dictionary(grouping: messages) { Self.monthKey($0.when, calendar: calendar) }
        for (month, items) in groups {
            var existing = try load(month: month)
            var seen = Set(existing.map(\.umid))
            var n = 0
            for m in items where seen.insert(m.umid).inserted {
                existing.append(m)
                n += 1
            }
            try write(month: month, messages: existing)
            added[month] = n
        }
        return added
    }

    public func remove(month: String) throws {
        try FileManager.default.removeItem(at: fileURL(month))
    }

    /// Sort de la base les vieux messages archivés et les place dans les archives compressées.
    /// Les fichiers sont écrits avant toute suppression : une interruption ne perd rien.
    @discardableResult
    public func compressOld(from store: MessageStore, before: Date) throws -> Int {
        let candidates = store.compressionCandidates(before: before)
        guard !candidates.isEmpty else { return 0 }
        try append(candidates)
        store.delete(ids: candidates.map(\.id))
        store.vacuum()
        return candidates.count
    }

    /// Remet un mois compressé dans la base (comme messages archivés), puis supprime le fichier.
    @discardableResult
    public func restore(month: String, into store: MessageStore) throws -> Int {
        let items = try load(month: month)
        var n = 0
        for var m in items {
            m.archived = true
            if try store.insert(m) != nil { n += 1 }
        }
        try remove(month: month)
        return n
    }
}
