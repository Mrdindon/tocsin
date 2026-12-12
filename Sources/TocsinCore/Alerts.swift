import Foundation

public enum RuleAction: String, Codable, CaseIterable, Sendable {
    /// Aucune bannière, aucun son : le message arrive seulement dans la liste.
    case silence
    /// Bannière sans son.
    case quiet
    /// Bannière et son, même si l'application est en sourdine.
    case normal
    /// Fenêtre d'alerte qui reste à l'écran jusqu'à ce qu'on la ferme (ignore Ne pas déranger).
    case insist

    public var label: String {
        switch self {
        case .silence: return "Silence complet"
        case .quiet: return "Bannière sans son"
        case .normal: return "Bannière et son"
        case .insist: return "Alerte persistante"
        }
    }
}

/// Règle d'alerte : la première règle active qui correspond l'emporte.
public struct AlertRule: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name = "Nouvelle règle"
    public var enabled = true
    /// Application visée (`nil` : toutes).
    public var aid: String? = nil
    /// Texte cherché dans le titre et le message (vide : tout correspond).
    public var pattern = ""
    public var isRegex = false
    /// Priorité exacte visée (`nil` : toutes).
    public var priority: Int? = nil
    public var action: RuleAction = .silence
    public var markRead = false
    public var archive = false
    /// Son Pushover à jouer à la place de celui du message (`nil` : inchangé).
    public var sound: String? = nil

    public init() {}

    public func matches(_ m: Message) -> Bool {
        guard enabled else { return false }
        if let aid, aid != m.aid { return false }
        if let priority, priority != m.priority { return false }
        let p = pattern.trimmingCharacters(in: .whitespaces)
        if p.isEmpty { return true }
        let haystack = m.title + "\n" + MessageText.plainText(m)
        if isRegex {
            guard let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) else { return false }
            return re.firstMatch(in: haystack, range: NSRange(haystack.startIndex..., in: haystack)) != nil
        }
        return haystack.range(of: p, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var markReadOnSelect = true
    public var showMenuBarExtra = true
    // Alertes
    public var playSounds = true
    public var defaultSound = "pushover"
    public var lowPriorityBanner = true
    public var quietHoursEnabled = false
    /// Minutes depuis minuit.
    public var quietStart = 22 * 60
    public var quietEnd = 7 * 60
    public var quietKeepsBanner = false
    /// Priorité à partir de laquelle un message passe outre Ne pas déranger et la pause.
    public var bypassPriority = 1
    public var snoozeUntil: Date? = nil
    public var mutedApps: [String] = []
    public var rules: [AlertRule] = []
    // Archivage
    /// Jours avant archivage automatique (0 : jamais).
    public var autoArchiveDays = 30
    public var autoArchiveOnlyRead = true
    /// Jours avant compression des messages archivés (0 : jamais).
    public var compressAfterDays = 180
    // Liens
    public var openLinksInBackground = false
    public var confirmUnusualSchemes = true

    public init() {}

    // Décodage tolérant : une clé absente garde sa valeur par défaut (réglages d'une version antérieure).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ current: T) -> T {
            ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? current
        }
        markReadOnSelect = get(.markReadOnSelect, markReadOnSelect)
        showMenuBarExtra = get(.showMenuBarExtra, showMenuBarExtra)
        playSounds = get(.playSounds, playSounds)
        defaultSound = get(.defaultSound, defaultSound)
        lowPriorityBanner = get(.lowPriorityBanner, lowPriorityBanner)
        quietHoursEnabled = get(.quietHoursEnabled, quietHoursEnabled)
        quietStart = get(.quietStart, quietStart)
        quietEnd = get(.quietEnd, quietEnd)
        quietKeepsBanner = get(.quietKeepsBanner, quietKeepsBanner)
        bypassPriority = get(.bypassPriority, bypassPriority)
        snoozeUntil = (try? c.decodeIfPresent(Date.self, forKey: .snoozeUntil)) ?? nil
        mutedApps = get(.mutedApps, mutedApps)
        rules = get(.rules, rules)
        autoArchiveDays = get(.autoArchiveDays, autoArchiveDays)
        autoArchiveOnlyRead = get(.autoArchiveOnlyRead, autoArchiveOnlyRead)
        compressAfterDays = get(.compressAfterDays, compressAfterDays)
        openLinksInBackground = get(.openLinksInBackground, openLinksInBackground)
        confirmUnusualSchemes = get(.confirmUnusualSchemes, confirmUnusualSchemes)
    }

    public func isSnoozed(at now: Date) -> Bool { snoozeUntil.map { $0 > now } ?? false }

    public func inQuietHours(at now: Date, calendar: Calendar = .current) -> Bool {
        guard quietHoursEnabled, quietStart != quietEnd else { return false }
        let c = calendar.dateComponents([.hour, .minute], from: now)
        let minute = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        return quietStart < quietEnd
            ? (minute >= quietStart && minute < quietEnd)
            : (minute >= quietStart || minute < quietEnd)  // plage qui traverse minuit
    }
}

/// Ce qu'il faut faire à l'arrivée d'un message.
public struct AlertDecision: Equatable, Sendable {
    public var banner = true
    public var sound = true
    public var persistent = false
    public var markRead = false
    public var archive = false
    public var soundName: String? = nil
    /// Explication lisible (affichée dans le détail du message et utile au débogage).
    public var reason = "Comportement par défaut"
}

public enum AlertEngine {
    /// Messages reçus en retard (Mac en veille, première synchronisation) : au-delà, ni bannière ni son.
    public static let freshness: TimeInterval = 10 * 60

    public static func decide(_ m: Message, settings: AppSettings, now: Date = Date(),
                              calendar: Calendar = .current) -> AlertDecision {
        var d = AlertDecision()
        d.soundName = m.sound

        // 1. Comportement de base selon la priorité Pushover.
        switch m.priority {
        case ...(-2):
            d.banner = false; d.sound = false; d.reason = "Priorité minimale : aucune alerte"
        case -1:
            d.banner = settings.lowPriorityBanner; d.sound = false; d.reason = "Priorité basse : sans son"
        case 0, 1:
            break
        default:
            d.persistent = m.needsAck
            d.reason = m.needsAck ? "Urgence : à acquitter" : "Urgence déjà acquittée"
        }
        let emergency = m.needsAck

        // 2. Application en sourdine (jamais pour une urgence à acquitter).
        if settings.mutedApps.contains(m.aid) && !emergency {
            d.banner = false; d.sound = false; d.reason = "Application en sourdine"
        }

        // 3. Première règle qui correspond : elle remplace ce qui précède.
        var ruleInsists = false
        if let rule = settings.rules.first(where: { $0.matches(m) }) {
            switch rule.action {
            case .silence: d.banner = false; d.sound = false; d.persistent = false
            case .quiet: d.banner = true; d.sound = false; d.persistent = false
            case .normal: d.banner = true; d.sound = true
            case .insist: d.banner = true; d.sound = true; d.persistent = true; ruleInsists = true
            }
            d.markRead = rule.markRead
            d.archive = rule.archive
            if let s = rule.sound, !s.isEmpty { d.soundName = s }
            d.reason = "Règle « \(rule.name) » : \(rule.action.label.lowercased())"
            if emergency && !d.persistent { return finish(d, settings) }  // urgence neutralisée par choix explicite
        }

        // 4. Pause et Ne pas déranger : ne touchent ni les urgences ni les priorités qui passent outre.
        let bypass = emergency || ruleInsists || m.priority >= settings.bypassPriority
        if !bypass {
            if settings.isSnoozed(at: now) {
                d.banner = false; d.sound = false; d.reason = "Alertes en pause"
            } else if settings.inQuietHours(at: now, calendar: calendar) {
                d.sound = false
                d.banner = d.banner && settings.quietKeepsBanner
                d.reason = "Ne pas déranger"
            }
        }

        // 5. Message ancien (reçu après une veille) : on ne dérange pas, sauf urgence.
        let stamp = TimeInterval(m.queuedDate ?? m.date)
        if !emergency && !ruleInsists && now.timeIntervalSince1970 - stamp > freshness {
            d.banner = false; d.sound = false; d.reason = "Message reçu en différé"
        }
        return finish(d, settings)
    }

    private static func finish(_ d: AlertDecision, _ settings: AppSettings) -> AlertDecision {
        var d = d
        if !settings.playSounds { d.sound = false }
        return d
    }
}
