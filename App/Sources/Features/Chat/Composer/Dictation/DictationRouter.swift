import Foundation

enum DictationEngineChoice: String {
    case system, onDevice
}

enum DictationEnginePreference {
    static let key = "dictation.engine"

    static func load(_ defaults: UserDefaults = .standard) -> DictationEngineChoice? {
        defaults.string(forKey: key).flatMap(DictationEngineChoice.init(rawValue:))
    }

    static func save(_ choice: DictationEngineChoice?, _ defaults: UserDefaults = .standard) {
        defaults.set(choice?.rawValue, forKey: key)
    }
}

enum DictationPlan: Equatable {
    case system
    case onDevice(DictationAsset)
    // First use: the on-device model or system dictation, remembered.
    case choose(DictationAsset, systemWorks: Bool)
    // On-device chosen (or system can't), and this language's model isn't here yet.
    case download(DictationAsset, systemWorks: Bool)
    case unavailable
}

enum DictationRouter {
    static func plan(choice: DictationEngineChoice?, model: DictationAsset?, installed: Bool, systemWorks: Bool) -> DictationPlan {
        guard let model else { return systemWorks ? .system : .unavailable }
        if installed { return choice == .system && systemWorks ? .system : .onDevice(model) }
        switch choice {
        case nil: return .choose(model, systemWorks: systemWorks)
        case .system: return systemWorks ? .system : .download(model, systemWorks: false)
        case .onDevice: return .download(model, systemWorks: systemWorks)
        }
    }
}
