import Foundation

/// One resource path for SwiftUI and AppKit. The app built by build-app.sh
/// carries the SwiftPM resource bundle in Contents/Resources; swift run
/// discovers the development copy through SwiftPM's generated accessor.
enum L10n {
    private static let resources: Bundle = {
        if Bundle.main.bundleURL.pathExtension == "app" {
            if let url = Bundle.main.url(forResource: "Wisp_Wisp", withExtension: "bundle"),
               let bundle = Bundle(url: url) {
                return bundle
            }
            return Bundle.main
        }
        return .module
    }()

    // View bodies and reminder labels can ask for strings on every edit.
    // Resolve the resource sub-bundles once, rather than walking the disk.
    private static let bundles: [String: Bundle] = {
        var result: [String: Bundle] = [:]
        for language in resources.localizations where language != "Base" {
            if let path = resources.path(forResource: language, ofType: "lproj"),
               let bundle = Bundle(path: path) {
                result[language] = bundle
            }
        }
        return result
    }()

    private static let preferredLanguage = language(for: Locale.preferredLanguages)

    static func language(for preferences: [String]) -> String {
        let supported = resources.localizations.filter { $0 != "Base" }.sorted()
        return Bundle.preferredLocalizations(from: supported, forPreferences: preferences).first ?? "en"
    }

    private static func bundle(for language: String) -> Bundle {
        // Select the localization explicitly: packaged and swift run have
        // different main bundles, but both should honor the Mac's languages.
        bundles[language] ?? bundles["en"] ?? resources
    }

    static func text(_ key: String, _ arguments: CVarArg..., language: String? = nil) -> String {
        let language = language ?? preferredLanguage
        let selected = bundle(for: language)
        let value = selected.localizedString(forKey: key, value: key, table: nil)
        // Do not treat literal syntax such as "20% of 150 =" as a format.
        guard !arguments.isEmpty else { return value }
        return String(format: value, locale: Locale(identifier: language), arguments: arguments)
    }

    static func words(_ count: Int, language: String? = nil) -> String {
        let language = language ?? preferredLanguage
        let selected = bundle(for: language)
        let fallback = count == 1 ? "%lld word" : "%lld words"
        let format = selected.localizedString(forKey: "words.count", value: fallback, table: nil)
        return String(format: format, locale: Locale(identifier: language), arguments: [Int64(count)])
    }
}
