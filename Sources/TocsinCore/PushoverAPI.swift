import Foundation
import Security

public struct PushoverSession: Codable, Equatable, Sendable {
    public var userKey: String
    public var secret: String
    public var deviceID: String
    public var deviceName: String
    public init(userKey: String, secret: String, deviceID: String, deviceName: String) {
        self.userKey = userKey
        self.secret = secret
        self.deviceID = deviceID
        self.deviceName = deviceName
    }
}

public enum PushoverError: Error, LocalizedError {
    case twoFactorRequired
    /// Rejected by the API (4xx): retrying as is would not help.
    case rejected(http: Int, messages: [String])
    /// Transient failure (network, 5xx, 429): can be retried later.
    case transient(String)

    public var errorDescription: String? {
        switch self {
        case .twoFactorRequired: return L("Two-factor code required.", "Code de validation en deux étapes requis.")
        case .rejected(let http, let messages):
            return messages.isEmpty ? L("Request rejected by Pushover (HTTP \(http)).", "Requête refusée par Pushover (HTTP \(http)).") : messages.joined(separator: " · ")
        case .transient(let s): return s
        }
    }
}

/// Client de l'Open Client API de Pushover (https://pushover.net/api/client).
public final class PushoverAPI: @unchecked Sendable {
    public static let webSocketURL = URL(string: "wss://client.pushover.net/push")!
    private let base = "https://api.pushover.net/1/"
    private let session: URLSession
    public let userAgent: String

    public init(userAgent: String) {
        self.userAgent = userAgent
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpAdditionalHeaders = ["User-Agent": userAgent]
        cfg.timeoutIntervalForRequest = 30
        session = URLSession(configuration: cfg)
    }

    static func formEncode(_ params: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let pairs = params.map { k, v in
            (k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k) + "="
                + (v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)
        }
        return Data(pairs.sorted().joined(separator: "&").utf8)
    }

    static func errorMessages(_ json: [String: Any]) -> [String] {
        if let list = json["errors"] as? [String] { return list }
        if let dict = json["errors"] as? [String: Any] {
            return dict.keys.sorted().flatMap { key -> [String] in
                ((dict[key] as? [String]) ?? []).map { "\(key) \($0)" }
            }
        }
        return []
    }

    private func call(_ request: URLRequest) async throws -> (http: Int, json: [String: Any]) {
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw PushoverError.transient(error.localizedDescription)
        }
        let http = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if http == 429 || http >= 500 { throw PushoverError.transient(L("Pushover unavailable (HTTP \(http)).", "Pushover indisponible (HTTP \(http)).")) }
        return (http, json)
    }

    private func post(_ path: String, _ params: [String: String]) async throws -> (http: Int, json: [String: Any]) {
        var req = URLRequest(url: URL(string: base + path)!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Self.formEncode(params)
        return try await call(req)
    }

    private func check(_ r: (http: Int, json: [String: Any])) throws {
        let status = (r.json["status"] as? NSNumber)?.intValue ?? 0
        guard status == 1 else { throw PushoverError.rejected(http: r.http, messages: Self.errorMessages(r.json)) }
    }

    /// Logs in. The password is neither stored nor logged.
    public func login(email: String, password: String, twofa: String?) async throws -> (userKey: String, secret: String) {
        var params = ["email": email, "password": password]
        if let twofa, !twofa.isEmpty { params["twofa"] = twofa }
        let r = try await post("users/login.json", params)
        if r.http == 412 { throw PushoverError.twoFactorRequired }
        try check(r)
        guard let key = r.json["id"] as? String, let secret = r.json["secret"] as? String else {
            throw PushoverError.rejected(http: r.http, messages: [L("Unexpected login response.", "Réponse de connexion inattendue.")])
        }
        return (key, secret)
    }

    /// Registers this computer as an Open Client device. Returns the device id.
    public func registerDevice(secret: String, name: String) async throws -> String {
        let r = try await post("devices.json", ["secret": secret, "name": name, "os": "O"])
        try check(r)
        guard let id = r.json["id"] as? String else {
            throw PushoverError.rejected(http: r.http, messages: [L("Unexpected registration response.", "Réponse d'enregistrement inattendue.")])
        }
        return id
    }

    /// Downloads the messages pending for the device.
    public func pendingMessages(_ s: PushoverSession) async throws -> [Message] {
        var comps = URLComponents(string: base + "messages.json")!
        comps.queryItems = [URLQueryItem(name: "secret", value: s.secret), URLQueryItem(name: "device_id", value: s.deviceID)]
        let r = try await call(URLRequest(url: comps.url!))
        try check(r)
        return ((r.json["messages"] as? [[String: Any]]) ?? []).compactMap(Message.init(json:))
    }

    /// Confirms reception: Pushover deletes messages up to and including `highest` from its servers.
    public func deleteMessages(_ s: PushoverSession, upTo highest: Int64) async throws {
        try check(try await post("devices/\(s.deviceID)/update_highest_message.json",
                                 ["secret": s.secret, "message": String(highest)]))
    }

    /// Acknowledges an emergency (priority 2), which stops the reminders on every device.
    public func acknowledge(_ s: PushoverSession, receipt: String) async throws {
        try check(try await post("receipts/\(receipt)/acknowledge.json", ["secret": s.secret]))
    }

    /// Downloads a public file (application icon, sound).
    public func download(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw PushoverError.transient(L("Download failed: \(url.lastPathComponent)", "Téléchargement impossible : \(url.lastPathComponent)"))
        }
        return data
    }

    public static func iconURL(_ icon: String) -> URL? {
        URL(string: "https://api.pushover.net/icons/\(icon).png")
    }

    public static func soundURL(_ sound: String) -> URL? {
        URL(string: "https://api.pushover.net/sounds/\(sound).mp3")
    }
}

/// Session storage in the macOS Keychain.
public enum Keychain {
    public static let service = "com.github.mrdindon.tocsin"

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    public static func save(_ data: Data, account: String) -> Bool {
        SecItemDelete(query(account) as CFDictionary)
        var q = query(account)
        q[kSecValueData as String] = data
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    public static func load(account: String) -> Data? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    public static func delete(account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
