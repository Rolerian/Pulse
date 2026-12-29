import Foundation

enum L10n {
    static let locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")

    static func text(_ key: String) -> String {
        Bundle.main.localizedString(forKey: key, value: key, table: nil)
    }

    static func format(_ key: String, _ value: String) -> String {
        String(format: text(key), locale: locale, value)
    }
}
