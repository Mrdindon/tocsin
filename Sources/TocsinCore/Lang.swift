import Foundation

/// Interface languages. Every user-facing string is written once, inline, in both languages.
public enum Language: String, Sendable, CaseIterable {
    case en, fr
}

public enum Lang {
    /// Language used by `L(_:_:)`. Set by the app at launch and whenever the setting changes.
    public static var current: Language = .en

    /// Resolves the "language" setting: "en", "fr", or anything else to follow the system.
    public static func resolve(_ setting: String, preferred: [String] = Locale.preferredLanguages) -> Language {
        if let forced = Language(rawValue: setting) { return forced }
        return (preferred.first ?? "en").lowercased().hasPrefix("fr") ? .fr : .en
    }
}

/// Picks the English or French text according to the current language.
public func L(_ en: String, _ fr: String) -> String {
    Lang.current == .fr ? fr : en
}
