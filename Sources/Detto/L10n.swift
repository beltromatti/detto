import Foundation

enum L10n {
    static let developmentLanguage = "en"
    static let language = resolve(preferred: Locale.preferredLanguages.first, available: Bundle.main.localizations)
    static let locale = Locale(identifier: language)

    private static let resources = resourceBundle(for: language, in: .main)
    private static let english = resourceBundle(for: developmentLanguage, in: .main)

    static func resolve(preferred: String?, available: [String]) -> String {
        var subtags = preferred?.replacingOccurrences(of: "_", with: "-").split(separator: "-") ?? []
        while !subtags.isEmpty {
            let tag = subtags.joined(separator: "-")
            if let match = available.first(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
                return match
            }
            subtags.removeLast()
        }
        return developmentLanguage
    }

    static func resourceBundle(for language: String, in bundle: Bundle) -> Bundle? {
        bundle.url(forResource: language, withExtension: "lproj").flatMap(Bundle.init(url:))
    }

    static func tr(_ key: String, _ arguments: CVarArg...) -> String {
        let fallback = english?.localizedString(forKey: key, value: key, table: nil) ?? key
        let format = resources?.localizedString(forKey: key, value: fallback, table: nil) ?? fallback
        return arguments.isEmpty ? format : String(format: format, locale: locale, arguments: arguments)
    }
}
