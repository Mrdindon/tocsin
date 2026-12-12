import Foundation

/// Un fragment de texte mis en forme, indépendant de toute bibliothèque d'interface.
public struct TextSpan: Equatable, Sendable {
    public var text: String
    public var bold = false
    public var italic = false
    public var underline = false
    public var color: String? = nil
    public var link: URL? = nil
    public init(_ text: String) { self.text = text }
}

public struct LinkItem: Identifiable, Hashable, Sendable {
    public var url: URL
    public var title: String?
    public var id: String { url.absoluteString }
    /// Vrai si le lien ouvre autre chose qu'une page web ou un courriel.
    public var isUnusualScheme: Bool { !MessageText.usualSchemes.contains(url.scheme?.lowercased() ?? "") }
}

/// Mise en forme et extraction des liens d'une notification.
public enum MessageText {
    public static let usualSchemes: Set<String> = ["http", "https", "mailto"]

    /// Fragments à afficher : HTML Pushover interprété si besoin, URL nues rendues cliquables.
    public static func spans(for m: Message) -> [TextSpan] {
        linkify(m.html ? parseHTML(m.body) : [TextSpan(m.body)])
    }

    public static func plainText(_ m: Message) -> String {
        m.html ? parseHTML(m.body).map(\.text).joined() : m.body
    }

    /// Tous les liens d'un message : l'URL supplémentaire d'abord, puis ceux du texte, sans doublon.
    public static func links(in m: Message) -> [LinkItem] {
        var out: [LinkItem] = []
        var seen = Set<String>()
        func add(_ url: URL, _ title: String?) {
            if seen.insert(url.absoluteString).inserted { out.append(LinkItem(url: url, title: title)) }
        }
        if let s = m.url, let u = url(from: s) { add(u, m.urlTitle) }
        for span in spans(for: m) {
            guard let u = span.link else { continue }
            let label = span.text.trimmingCharacters(in: .whitespacesAndNewlines)
            add(u, label == u.absoluteString || label.isEmpty ? nil : label)
        }
        return out
    }

    public static func url(from s: String) -> URL? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let u = URL(string: t) ?? URL(string: t.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""),
              u.scheme != nil else { return nil }
        return u
    }

    // MARK: URL nues

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    public static func linkify(_ spans: [TextSpan]) -> [TextSpan] {
        guard let detector else { return spans }
        var out: [TextSpan] = []
        for span in spans {
            if span.link != nil || span.text.isEmpty {
                out.append(span)
                continue
            }
            let ns = span.text as NSString
            var cursor = 0
            for match in detector.matches(in: span.text, range: NSRange(location: 0, length: ns.length)) {
                guard let u = match.url else { continue }
                if match.range.location > cursor {
                    var before = span
                    before.text = ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                    out.append(before)
                }
                var linked = span
                linked.text = ns.substring(with: match.range)
                linked.link = u
                out.append(linked)
                cursor = match.range.location + match.range.length
            }
            if cursor < ns.length {
                var rest = span
                rest.text = ns.substring(from: cursor)
                out.append(rest)
            }
        }
        return out
    }

    // MARK: Sous-ensemble HTML de Pushover (<b> <i> <u> <font color> <a href>)

    public static func parseHTML(_ html: String) -> [TextSpan] {
        var out: [TextSpan] = []
        var bold = 0, italic = 0, underline = 0
        var colors: [String] = []
        var links: [URL?] = []
        var text = ""

        func flush() {
            guard !text.isEmpty else { return }
            var s = TextSpan(decodeEntities(text))
            s.bold = bold > 0
            s.italic = italic > 0
            s.underline = underline > 0
            s.color = colors.last
            s.link = links.last ?? nil
            out.append(s)
            text = ""
        }

        var i = html.startIndex
        while i < html.endIndex {
            let c = html[i]
            if c == "<", let close = html[i...].firstIndex(of: ">") {
                let inner = String(html[html.index(after: i)..<close])
                if let first = inner.first, first.isLetter || first == "/" {
                    let closing = first == "/"
                    let body = closing ? String(inner.dropFirst()) : inner
                    let name = body.prefix { $0.isLetter || $0.isNumber }.lowercased()
                    switch name {
                    case "b", "strong": flush(); bold = max(0, bold + (closing ? -1 : 1))
                    case "i", "em": flush(); italic = max(0, italic + (closing ? -1 : 1))
                    case "u": flush(); underline = max(0, underline + (closing ? -1 : 1))
                    case "font":
                        flush()
                        if closing { _ = colors.popLast() } else { colors.append(attribute("color", in: body) ?? colors.last ?? "") }
                    case "a":
                        flush()
                        if closing { _ = links.popLast() } else { links.append(attribute("href", in: body).flatMap { url(from: decodeEntities($0)) }) }
                    case "br": text.append("\n")
                    default: break  // balise inconnue : ignorée, son contenu reste affiché
                    }
                    i = html.index(after: close)
                    continue
                }
            }
            text.append(c)
            i = html.index(after: i)
        }
        flush()
        return out.map { s in
            var s = s
            if s.color == "" { s.color = nil }
            return s
        }
    }

    static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = "\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let ns = tag as NSString
        guard let m = re.firstMatch(in: tag, range: NSRange(location: 0, length: ns.length)) else { return nil }
        for g in 1...3 where m.range(at: g).location != NSNotFound {
            return ns.substring(with: m.range(at: g))
        }
        return nil
    }

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = ""
        var i = s.startIndex
        let named: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}"]
        while i < s.endIndex {
            if s[i] == "&", let semi = s[i...].firstIndex(of: ";"), s.distance(from: i, to: semi) <= 9 {
                let name = String(s[s.index(after: i)..<semi])
                var decoded: String? = named[name]
                if decoded == nil, name.hasPrefix("#") {
                    let digits = name.dropFirst()
                    let code = digits.hasPrefix("x") || digits.hasPrefix("X")
                        ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
                    decoded = code.flatMap(Unicode.Scalar.init).map { String($0) }
                }
                if let decoded {
                    out += decoded
                    i = s.index(after: semi)
                    continue
                }
            }
            out.append(s[i])
            i = s.index(after: i)
        }
        return out
    }
}
