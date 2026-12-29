import Foundation

enum DictationError: LocalizedError, CustomNSError {
    case microphoneDenied, unsupportedLanguage, noAudioFormat, noInput, modelDownloadFailed, modelDamaged

    static var errorDomain: String { "Nyatabi.DictationError" }

    var errorCode: Int {
        switch self {
        case .microphoneDenied: 1
        case .unsupportedLanguage: 2
        case .noAudioFormat: 3
        case .noInput: 4
        case .modelDownloadFailed: 5
        case .modelDamaged: 6
        }
    }

    var errorDescription: String? {
        switch self {
        case .microphoneDenied: String(localized: "Allow microphone access in Settings to dictate.")
        case .unsupportedLanguage: String(localized: "Dictation isn't available in this keyboard language yet.")
        case .noAudioFormat, .noInput: String(localized: "Dictation couldn't start. Try again.")
        case .modelDownloadFailed, .modelDamaged: String(localized: "The speech model couldn't be downloaded.")
        }
    }
}
