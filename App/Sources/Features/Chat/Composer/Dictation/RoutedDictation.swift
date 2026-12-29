import AppDiagnostics
import UIKit

enum DictationPromptAnswer {
    case download, system, cancel
}

@MainActor
protocol DictationPrompting {
    // First use: the model, or system dictation (remembered).
    func choose(_ model: DictationAsset, language: String, systemWorks: Bool) async -> DictationPromptAnswer
    // A language whose model isn't here yet: download, or system dictation this time.
    func confirmDownload(_ model: DictationAsset, language: String, systemWorks: Bool) async -> DictationPromptAnswer
    func downloadFailed()
}

// The composer's one engine: picks system dictation or TinyASR per DictationRouter, asks and downloads when needed.
@MainActor
final class RoutedDictation: ComposerDictating {
    static let shared = RoutedDictation(system: SpeechDictation.shared, onDevice: TinyASRDictation.shared, store: .shared, prompt: DictationAlert())

    private let system: ComposerDictating?
    private let onDevice: ComposerDictating
    private let store: DictationModelStore
    private let prompt: DictationPrompting
    private let defaults: UserDefaults
    private let systemSupports: (String) async -> Bool
    private let catalog: (String) -> DictationAsset?
    private var preparing: Task<Void, Never>?
    private var active: ComposerDictating?

    init(system: ComposerDictating?, onDevice: ComposerDictating, store: DictationModelStore, prompt: DictationPrompting,
         defaults: UserDefaults = .standard, systemSupports: ((String) async -> Bool)? = nil,
         catalog: @escaping (String) -> DictationAsset? = DictationModelCatalog.model(for:)) {
        self.system = system
        self.onDevice = onDevice
        self.store = store
        self.prompt = prompt
        self.defaults = defaults
        self.systemSupports = systemSupports ?? { await SpeechDictation.supports($0) }
        self.catalog = catalog
    }

    func start(language: String?, onEvent: @escaping @MainActor (DictationEvent) -> Void) {
        stop()
        let language = language ?? Locale.current.identifier
        preparing = Task { [weak self] in
            guard let self else { return }
            let engine = await choose(language, onEvent: onEvent)
            guard !Task.isCancelled else { return onEvent(.ended(nil)) }
            preparing = nil
            guard let engine else { return }
            active = engine
            engine.start(language: language, onEvent: onEvent)
        }
    }

    func stop() {
        if let preparing {
            self.preparing = nil
            preparing.cancel()
        }
        active?.stop()
        active = nil
    }

    // nil after it has ended the session itself (cancelled, failed, nothing can dictate this language).
    private func choose(_ language: String, onEvent: @escaping @MainActor (DictationEvent) -> Void) async -> ComposerDictating? {
        let model = catalog(language)
        let systemWorks = system == nil ? false : await systemSupports(language)
        let choice = DictationEnginePreference.load(defaults)
        let plan = DictationRouter.plan(choice: choice, model: model, installed: model.map(store.isInstalled) ?? false, systemWorks: systemWorks)
        switch plan {
        case .system:
            return system
        case .onDevice:
            return onDevice
        case .unavailable:
            onEvent(.ended(DictationError.unsupportedLanguage))
            return nil
        case .choose(let model, let systemWorks):
            let answer = await prompt.choose(model, language: language, systemWorks: systemWorks)
            if Task.isCancelled { return nil }
            if answer == .system { DictationEnginePreference.save(.system, defaults) }
            // Only a real choice is remembered: "download for a language system can't do" isn't one.
            if answer == .download, systemWorks || system == nil { DictationEnginePreference.save(.onDevice, defaults) }
            return await follow(answer, model: model, systemWorks: systemWorks, onEvent: onEvent)
        case .download(let model, let systemWorks):
            let answer = await prompt.confirmDownload(model, language: language, systemWorks: systemWorks)
            if Task.isCancelled { return nil }
            return await follow(answer, model: model, systemWorks: systemWorks, onEvent: onEvent)
        }
    }

    private func follow(_ answer: DictationPromptAnswer, model: DictationAsset, systemWorks: Bool,
                        onEvent: @escaping @MainActor (DictationEvent) -> Void) async -> ComposerDictating? {
        switch answer {
        case .cancel:
            onEvent(.ended(nil))
            return nil
        case .system:
            return system
        case .download:
            onEvent(.downloading(0))
            do {
                try await store.download(model) { fraction in onEvent(.downloading(fraction)) }
                return onDevice
            } catch {
                if Task.isCancelled { return nil }
                await NetworkDiagnostics.shared.record(.init("composer.dictation.download"), phase: "failed", error: error)
                guard systemWorks else {
                    onEvent(.ended(DictationError.modelDownloadFailed))
                    return nil
                }
                prompt.downloadFailed()
                return system
            }
        }
    }
}
