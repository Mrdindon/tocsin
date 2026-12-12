import Foundation

public enum RuleAction: String, Codable, CaseIterable, Sendable {
    /// No banner, no sound: the message only shows up in the list.
    case silence
    /// Banner without sound.
    case quiet
    /// Banner and sound, even when the app is muted.
    case normal
    /// Alert window that stays on screen until dismissed (ignores Do Not Disturb).
    case insist

    public var label: String {
        switch self {
        case .silence: return L("Silent", "Silence complet")
        case .quiet: return L("Banner without sound", "Bannière sans son")
        case .normal: return L("Banner and sound", "Bannière et son")
        case .insist: return L("Persistent alert", "Alerte persistante")
        }
    }
}

/// Alert rule: the first enabled rule that matches wins.
public struct AlertRule: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name = L("New rule", "Nouvelle règle")
    public var enabled = true
    /// Target application (`nil`: any).
    public var aid: String? = nil
    /// Text searched in the title and message (empty: matches everything).
    public var pattern = ""
    public var isRegex = false
    /// Exact priority to match (`nil`: any).
    public var priority: Int? = nil
    public var action: RuleAction = .silence
    public var markRead = false
    public var archive = false
    /// Pushover sound to play instead of the message's own (`nil`: unchanged).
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
    /// Interface language: "auto" (follow the system), "en" or "fr".
    public var language = "auto"
    public var markReadOnSelect = true
    public var showMenuBarExtra = true
    /// When the last window closes, leave the Dock and keep only the menu bar icon.
    public var reduceToMenuBar = true
    // Alerts
    public var playSounds = true
    public var defaultSound = "pushover"
    public var lowPriorityBanner = true
    public var quietHoursEnabled = false
    /// Minutes since midnight.
    public var quietStart = 22 * 60
    public var quietEnd = 7 * 60
    public var quietKeepsBanner = false
    /// Priority from which a message bypasses Do Not Disturb and pause.
    public var bypassPriority = 1
    public var snoozeUntil: Date? = nil
    public var mutedApps: [String] = []
    public var rules: [AlertRule] = []
    // Archiving
    /// Days before automatic archiving (0: never).
    public var autoArchiveDays = 30
    public var autoArchiveOnlyRead = true
    /// Days before archived messages are compressed (0: never).
    public var compressAfterDays = 180
    // Links
    public var openLinksInBackground = false
    public var confirmUnusualSchemes = true
    // Pictures
    /// Servers asked for the picture of a notification (the password is in the Keychain).
    public var imageSources: [ImageSource] = []

    public init() {}

    // Lenient decoding: a missing key keeps its default (settings from an older version).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ current: T) -> T {
            ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? current
        }
        language = get(.language, language)
        markReadOnSelect = get(.markReadOnSelect, markReadOnSelect)
        showMenuBarExtra = get(.showMenuBarExtra, showMenuBarExtra)
        reduceToMenuBar = get(.reduceToMenuBar, reduceToMenuBar)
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
        imageSources = get(.imageSources, imageSources)
    }

    public func isSnoozed(at now: Date) -> Bool { snoozeUntil.map { $0 > now } ?? false }

    public func inQuietHours(at now: Date, calendar: Calendar = .current) -> Bool {
        guard quietHoursEnabled, quietStart != quietEnd else { return false }
        let c = calendar.dateComponents([.hour, .minute], from: now)
        let minute = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        return quietStart < quietEnd
            ? (minute >= quietStart && minute < quietEnd)
            : (minute >= quietStart || minute < quietEnd)  // range that crosses midnight
    }
}

/// What to do when a message arrives.
public struct AlertDecision: Equatable, Sendable {
    public var banner = true
    public var sound = true
    public var persistent = false
    public var markRead = false
    public var archive = false
    public var soundName: String? = nil
    /// Human-readable explanation (useful when debugging rules).
    public var reason = L("Default behavior", "Comportement par défaut")
}

public enum AlertEngine {
    /// Messages received late (Mac asleep, first sync): past this delay, no banner and no sound.
    public static let freshness: TimeInterval = 10 * 60

    public static func decide(_ m: Message, settings: AppSettings, now: Date = Date(),
                              calendar: Calendar = .current) -> AlertDecision {
        var d = AlertDecision()
        d.soundName = m.sound

        // 1. Base behavior from the Pushover priority.
        switch m.priority {
        case ...(-2):
            d.banner = false; d.sound = false; d.reason = L("Lowest priority: no alert", "Priorité minimale : aucune alerte")
        case -1:
            d.banner = settings.lowPriorityBanner; d.sound = false; d.reason = L("Low priority: no sound", "Priorité basse : sans son")
        case 0, 1:
            break
        default:
            d.persistent = m.needsAck
            d.reason = m.needsAck ? L("Emergency: needs acknowledgment", "Urgence : à acquitter") : L("Emergency already acknowledged", "Urgence déjà acquittée")
        }
        let emergency = m.needsAck

        // 2. Muted app (never for an emergency awaiting acknowledgment).
        if settings.mutedApps.contains(m.aid) && !emergency {
            d.banner = false; d.sound = false; d.reason = L("App muted", "Application en sourdine")
        }

        // 3. First matching rule: it overrides everything above.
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
            d.reason = L("Rule “\(rule.name)”: \(rule.action.label.lowercased())", "Règle « \(rule.name) » : \(rule.action.label.lowercased())")
            if emergency && !d.persistent { return finish(d, settings) }  // emergency silenced by an explicit rule
        }

        // 4. Pause and Do Not Disturb: never affect emergencies or bypassing priorities.
        let bypass = emergency || ruleInsists || m.priority >= settings.bypassPriority
        if !bypass {
            if settings.isSnoozed(at: now) {
                d.banner = false; d.sound = false; d.reason = L("Alerts paused", "Alertes en pause")
            } else if settings.inQuietHours(at: now, calendar: calendar) {
                d.sound = false
                d.banner = d.banner && settings.quietKeepsBanner
                d.reason = L("Do Not Disturb", "Ne pas déranger")
            }
        }

        // 5. Old message (received after sleep): stay quiet, unless it is an emergency.
        let stamp = TimeInterval(m.queuedDate ?? m.date)
        if !emergency && !ruleInsists && now.timeIntervalSince1970 - stamp > freshness {
            d.banner = false; d.sound = false; d.reason = L("Message received late", "Message reçu en différé")
        }
        return finish(d, settings)
    }

    private static func finish(_ d: AlertDecision, _ settings: AppSettings) -> AlertDecision {
        var d = d
        if !settings.playSounds { d.sound = false }
        return d
    }
}
