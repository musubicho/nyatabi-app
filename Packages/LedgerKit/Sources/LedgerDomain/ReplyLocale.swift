import Foundation

extension Locale {
    // Follows the language the UI resolved to, not Locale.current: a phone in an unsupported language sees the English UI and must get English replies.
    public static var reply: Locale {
        let language = Locale.Language(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        return Locale(languageCode: language.languageCode, script: language.script, languageRegion: Locale.current.region)
    }
}
