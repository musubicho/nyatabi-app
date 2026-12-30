import UIKit

// The download questions as centred alerts over whatever is on screen.
@MainActor
struct DictationAlert: DictationPrompting {
    func choose(_ model: DictationAsset, language: String, systemWorks: Bool) async -> DictationPromptAnswer {
        let size = Self.size(model)
        if systemWorks {
            // Chinese: the model gets amounts right where system dictation drops or adds a digit (dictation bench, 2026-12-30).
            let chinese = Locale.Language(identifier: language).languageCode == .chinese
            return await ask(
                title: String(localized: "On-Device Speech Model"),
                message: chinese
                    ? String(localized: "Dictate with a speech model that runs on this iPhone. It hears amounts in Chinese more reliably than system dictation. It's a one-time download of \(size).")
                    : String(localized: "Dictate with a speech model that runs on this iPhone and covers more languages. It's a one-time download of \(size)."),
                download: String(localized: "Download"),
                other: (String(localized: "Use System Dictation"), .system),
                preferDownload: chinese
            )
        }
        return await ask(
            title: String(localized: "On-Device Speech Model"),
            message: Self.downloadMessage(model, language: language, systemWorks: false, deviceHasSystem: SpeechDictation.shared != nil),
            download: String(localized: "Download"),
            other: (String(localized: "Not Now"), .cancel),
            preferDownload: true
        )
    }

    func confirmDownload(_ model: DictationAsset, language: String, systemWorks: Bool) async -> DictationPromptAnswer {
        await ask(
            title: String(localized: "Download Speech Model?"),
            message: Self.downloadMessage(model, language: language, systemWorks: systemWorks, deviceHasSystem: SpeechDictation.shared != nil),
            download: String(localized: "Download"),
            other: systemWorks ? (String(localized: "Use System Dictation"), .system) : (String(localized: "Not Now"), .cancel),
            preferDownload: true
        )
    }

    func downloadFailed() {
        Toast.show(String(localized: "The speech model couldn't be downloaded."), style: .failure)
    }

    private func ask(title: String, message: String, download: String, other: (String, DictationPromptAnswer), preferDownload: Bool) async -> DictationPromptAnswer {
        guard let presenter = Self.presenter else { return .cancel }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            let downloadAction = UIAlertAction(title: download, style: .default) { _ in continuation.resume(returning: .download) }
            let otherAction = UIAlertAction(title: other.0, style: other.1 == .cancel ? .cancel : .default) { _ in continuation.resume(returning: other.1) }
            alert.addAction(otherAction)
            alert.addAction(downloadAction)
            alert.preferredAction = preferDownload ? downloadAction : otherAction
            presenter.present(alert, animated: true)
        }
    }

    static func downloadMessage(_ model: DictationAsset, language: String, systemWorks: Bool, deviceHasSystem: Bool) -> String {
        let size = size(model)
        if systemWorks { return String(localized: "Dictating in \(name(language)) needs a one-time download of \(size).") }
        if !deviceHasSystem { return String(localized: "System dictation isn't available on this device. Download a speech model (\(size)) to dictate?") }
        return String(localized: "System dictation doesn't support \(name(language)). Download a speech model (\(size)) to dictate in it?")
    }

    static func size(_ model: DictationAsset) -> String {
        ByteCountFormatter.string(fromByteCount: model.bytes, countStyle: .file)
    }

    static func name(_ language: String) -> String {
        Locale.current.localizedString(forIdentifier: language) ?? language
    }

    private static var presenter: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var top = scene?.keyWindow?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}
