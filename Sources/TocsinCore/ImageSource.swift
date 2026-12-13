import CryptoKit
import Foundation

/// A server Tocsin may ask for the picture that goes with a notification.
///
/// The Open Client API never delivers image attachments, so for camera alerts the picture is
/// fetched from the user's own Blue Iris server instead. The password lives in the Keychain.
public struct ImageSource: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var enabled = true
    /// Pushover application whose messages come from this server.
    public var aid = ""
    /// Server address, for example `http://192.0.2.10:81`.
    public var baseURL = ""
    public var username = ""

    public init() {}

    public var keychainAccount: String { "imagesource-\(id.uuidString)" }
    /// An empty `aid` means: any application whose message carries a Blue Iris link.
    public var isUsable: Bool { enabled && BlueIris.base(baseURL) != nil }
}

public enum BlueIrisError: Error, LocalizedError, Equatable {
    case badAddress
    case unreachable(String)
    case loginFailed(String)
    case noAlert
    case notAnImage

    public var errorDescription: String? {
        switch self {
        case .badAddress: return L("The server address is not valid.", "L'adresse du serveur n'est pas valide.")
        case .unreachable(let s): return L("Server unreachable: \(s)", "Serveur injoignable : \(s)")
        case .loginFailed(let s):
            return s.isEmpty ? L("Login refused by the server.", "Connexion refusée par le serveur.")
                             : L("Login refused by the server: \(s)", "Connexion refusée par le serveur : \(s)")
        case .noAlert: return L("No matching alert on the server.", "Aucune alerte correspondante sur le serveur.")
        case .notAnImage: return L("The server did not return an image.", "Le serveur n'a pas renvoyé d'image.")
        }
    }
}

/// Blue Iris conventions, kept free of networking so they can be checked offline.
public enum BlueIris {
    /// How far the alert may be from the notification, in seconds: the alert is recorded when it
    /// triggers, the notification leaves once the server has finished analysing it.
    public static let secondsBefore: Int64 = 180
    public static let secondsAfter: Int64 = 60

    /// Normalises what the user typed: `192.0.2.10:81` becomes `http://192.0.2.10:81`.
    public static func base(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = "http://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    /// Camera short name carried by the notification link (`blueiris://?camera=Front&alerts`).
    public static func camera(in m: Message) -> String? {
        guard let raw = m.url, raw.lowercased().hasPrefix("blueiris:"), let mark = raw.firstIndex(of: "?") else { return nil }
        for pair in raw[raw.index(after: mark)...].split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, parts[0].lowercased() == "camera" else { continue }
            let name = String(parts[1]).removingPercentEncoding ?? String(parts[1])
            return name.isEmpty ? nil : name
        }
        return nil
    }

    /// Answer to the login challenge: MD5("user:session:password"), as the server expects.
    public static func loginResponse(user: String, session: String, password: String) -> String {
        Insecure.MD5.hash(data: Data("\(user):\(session):\(password)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Picks, in an `alertlist` answer, the alert of `camera` closest to `date`, and returns its
    /// database locator (`@record.ext`). Nothing when no alert is close enough: better no picture
    /// than the wrong one.
    public static func pickAlert(_ list: [[String: Any]], camera: String, near date: Int64) -> String? {
        pickAlertEntry(list, camera: camera, near: date)?["path"] as? String
    }

    /// Milliseconds between the start of an alert and the moment it was triggered (0 when unknown).
    public static func triggerDelay(_ entry: [String: Any]) -> Int64 {
        guard let start = (entry["offset"] as? NSNumber)?.int64Value,
              let trigger = (entry["triggeroffset"] as? NSNumber)?.int64Value, trigger > start else { return 0 }
        return min(trigger - start, 60_000)
    }

    /// Same choice as `pickAlert`, returning the whole entry.
    public static func pickAlertEntry(_ list: [[String: Any]], camera: String, near date: Int64) -> [String: Any]? {
        var best: (entry: [String: Any], distance: Int64)?
        for entry in list {
            guard let path = entry["path"] as? String, !path.isEmpty,
                  let when = (entry["date"] as? NSNumber)?.int64Value else { continue }
            if let cam = entry["camera"] as? String, cam.caseInsensitiveCompare(camera) != .orderedSame { continue }
            guard when >= date - secondsBefore, when <= date + secondsAfter else { continue }
            let distance = abs(when - date)
            if best == nil || distance < best!.distance { best = (entry, distance) }
        }
        return best?.entry
    }

    /// Address of the server's web interface opened on one alert (`path` is its `@record.ext`).
    public static func eventURL(base: String, path: String) -> URL? {
        guard let base = BlueIris.base(base) else { return nil }
        var record = path.hasPrefix("@") ? String(path.dropFirst()) : path
        if let dot = record.firstIndex(of: ".") { record = String(record[..<dot]) }
        guard !record.isEmpty, record.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        return URL(string: base.absoluteString + "/ui3.htm?rec=\(record)&maximize=1")
    }

    public static func isImage(_ data: Data) -> Bool {
        let b = [UInt8](data.prefix(4))
        guard b.count == 4 else { return false }
        return (b[0] == 0xFF && b[1] == 0xD8) || (b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47)
    }
}

/// Minimal client for the Blue Iris web server: JSON interface for login and the alert list,
/// then a plain request for the alert picture.
public final class BlueIrisClient: @unchecked Sendable {
    private let base: URL
    private let username: String
    private let password: String
    private let http: URLSession

    public init(source: ImageSource, password: String, userAgent: String) throws {
        guard let base = BlueIris.base(source.baseURL) else { throw BlueIrisError.badAddress }
        self.base = base
        self.username = source.username
        self.password = password
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpAdditionalHeaders = ["User-Agent": userAgent]
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 30
        http = URLSession(configuration: cfg)
    }

    private func json(_ body: [String: Any]) async throws -> [String: Any] {
        var req = URLRequest(url: base.appendingPathComponent("json"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data
        do {
            (data, _) = try await http.data(for: req)
        } catch {
            throw BlueIrisError.unreachable(error.localizedDescription)
        }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw BlueIrisError.unreachable(L("unexpected answer (is this a Blue Iris server?)", "réponse inattendue (est-ce bien un serveur Blue Iris ?)"))
        }
        return object
    }

    /// Opens a session. Returns its key and the name the server gives itself.
    public func login() async throws -> (session: String, systemName: String) {
        let hello = try await json(["cmd": "login"])
        guard let session = hello["session"] as? String, !session.isEmpty else { throw BlueIrisError.loginFailed("") }
        let answer = try await json(["cmd": "login", "session": session,
                                     "response": BlueIris.loginResponse(user: username, session: session, password: password)])
        let data = answer["data"] as? [String: Any] ?? [:]
        guard (answer["result"] as? String) == "success" else {
            throw BlueIrisError.loginFailed((data["reason"] as? String) ?? "")
        }
        return (session, (data["system name"] as? String) ?? "")
    }

    public func logout(_ session: String) async {
        _ = try? await json(["cmd": "logout", "session": session])
    }

    private func picture(_ path: String, session: String, full: Bool) async throws -> Data {
        try await get("/alerts/", path, session: session, query: (full ? "?fulljpeg&session=" : "?session=") + session)
    }

    /// The frame of the recording at the moment of the alert: full size, unlike the saved thumbnail.
    private func frame(_ path: String, session: String, at ms: Int64) async throws -> Data {
        try await get("/file/clips/", path, session: session, query: "?time=\(ms)&session=" + session)
    }

    private func get(_ folder: String, _ path: String, session: String, query: String) async throws -> Data {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "?&#")
        let name = path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
        guard let url = URL(string: base.absoluteString + folder + name + query) else { throw BlueIrisError.noAlert }
        var req = URLRequest(url: url)
        req.setValue("session=\(session)", forHTTPHeaderField: "Cookie")
        do {
            let (data, response) = try await http.data(for: req)
            guard (response as? HTTPURLResponse)?.statusCode == 200, BlueIris.isImage(data) else { throw BlueIrisError.notAnImage }
            return data
        } catch let error as BlueIrisError {
            throw error
        } catch {
            throw BlueIrisError.unreachable(error.localizedDescription)
        }
    }

    /// The record (`@record.ext`) of the alert of `camera` around `date`.
    public func alertRecord(camera: String, at date: Int64) async throws -> String {
        let (session, _) = try await login()
        let answer = try? await json(["cmd": "alertlist", "session": session, "camera": camera,
                                      "startdate": date - BlueIris.secondsBefore - 60,
                                      "enddate": date + BlueIris.secondsAfter + 60])
        await logout(session)
        guard let path = BlueIris.pickAlert((answer?["data"] as? [[String: Any]]) ?? [], camera: camera, near: date) else {
            throw BlueIrisError.noAlert
        }
        return path
    }

    /// The picture saved for the alert of `camera` around `date`.
    /// `attempts` > 1 waits for an alert that the server has not finished recording yet.
    public func alertImage(camera: String, at date: Int64, attempts: Int = 1) async throws -> Data {
        let (session, _) = try await login()
        do {
            var entry: [String: Any]?
            for attempt in 0..<max(1, attempts) {
                if attempt > 0 { try? await Task.sleep(nanoseconds: 2_000_000_000) }
                let answer = try await json(["cmd": "alertlist", "session": session, "camera": camera,
                                             "startdate": date - BlueIris.secondsBefore - 60,
                                             "enddate": date + BlueIris.secondsAfter + 60])
                entry = BlueIris.pickAlertEntry((answer["data"] as? [[String: Any]]) ?? [], camera: camera, near: date)
                if entry != nil { break }
            }
            guard let entry, let path = entry["path"] as? String else { throw BlueIrisError.noAlert }
            let data: Data
            do {
                // The high-definition picture, when the server kept one.
                data = try await picture(path, session: session, full: true)
            } catch BlueIrisError.notAnImage {
                // Otherwise the frame of the recording, and as a last resort the small thumbnail.
                do {
                    data = try await frame(path, session: session, at: BlueIris.triggerDelay(entry))
                } catch BlueIrisError.notAnImage {
                    data = try await picture(path, session: session, full: false)
                }
            }
            await logout(session)
            return data
        } catch {
            await logout(session)
            throw error
        }
    }
}
