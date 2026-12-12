import Foundation

public enum ExportFormat: String, CaseIterable, Identifiable, Sendable {
    case json, csv, markdown
    public var id: String { rawValue }
    public var fileExtension: String { self == .markdown ? "md" : rawValue }
    public var label: String {
        switch self {
        case .json: return "JSON"
        case .csv: return "CSV"
        case .markdown: return "Markdown"
        }
    }
}

public enum Exporter {
    private static func iso(_ m: Message) -> String {
        let f = ISO8601DateFormatter()
        f.timeZone = .current
        return f.string(from: m.when)
    }

    public static func export(_ messages: [Message], format: ExportFormat) throws -> Data {
        switch format {
        case .json: return try json(messages)
        case .csv: return csv(messages)
        case .markdown: return markdown(messages)
        }
    }

    static func json(_ messages: [Message]) throws -> Data {
        let rows: [[String: Any]] = messages.map { m in
            var o: [String: Any] = [
                "umid": m.umid, "date": iso(m), "timestamp": m.date, "app": m.app, "aid": m.aid,
                "title": m.title, "message": m.body, "priority": m.priority, "html": m.html,
                "read": m.read, "starred": m.starred, "archived": m.archived, "acked": m.acked,
                "links": MessageText.links(in: m).map(\.url.absoluteString),
            ]
            if let u = m.url { o["url"] = u }
            if let t = m.urlTitle { o["url_title"] = t }
            if let s = m.sound { o["sound"] = s }
            return o
        }
        return try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    static func csvField(_ s: String) -> String {
        s.contains(where: { $0 == "\"" || $0 == "," || $0 == "\n" || $0 == "\r" })
            ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            : s
    }

    static func csv(_ messages: [Message]) -> Data {
        var lines = ["date,app,title,message,priority,url,url_title,read,starred,archived,umid"]
        for m in messages {
            let fields = [iso(m), m.app, m.title, MessageText.plainText(m), String(m.priority), m.url ?? "", m.urlTitle ?? "",
                          m.read ? "1" : "0", m.starred ? "1" : "0", m.archived ? "1" : "0", m.umid]
            lines.append(fields.map(csvField).joined(separator: ","))
        }
        // UTF-8 BOM so that Excel and Numbers detect the encoding.
        return Data([0xEF, 0xBB, 0xBF]) + Data(lines.joined(separator: "\r\n").utf8)
    }

    static func markdown(_ messages: [Message]) -> Data {
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        let time = DateFormatter()
        time.dateFormat = "HH:mm"
        var out = "# Notifications (\(messages.count))\n"
        var currentDay = ""
        for m in messages {
            let d = day.string(from: m.when)
            if d != currentDay {
                currentDay = d
                out += "\n## \(d)\n\n"
            }
            let title = m.title.isEmpty ? "" : " — \(m.title)"
            out += "- **\(time.string(from: m.when)) · \(m.app)\(title)**"
            if m.priority != 0 { out += L(" _(\(Priority.label(m.priority).lowercased()) priority)_", " _(priorité \(Priority.label(m.priority).lowercased()))_") }
            out += "\n"
            for line in MessageText.plainText(m).split(separator: "\n", omittingEmptySubsequences: false) {
                out += "  \(line)  \n"
            }
            for link in MessageText.links(in: m) {
                out += "  [\(link.title ?? link.url.absoluteString)](\(link.url.absoluteString))\n"
            }
        }
        return Data(out.utf8)
    }
}
