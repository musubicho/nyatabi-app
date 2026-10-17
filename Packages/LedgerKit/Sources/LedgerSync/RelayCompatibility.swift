import Foundation
import Synchronization

public final class RelayCompatibility: Sendable {
    private struct State {
        var checked = false
        var revision = 0
        var changed: (@Sendable () -> Void)?
    }

    private let state = Mutex(State())
    nonisolated(unsafe) private let defaults: UserDefaults
    private let key: String
    private let appVersion: String

    init(baseURL: URL, appVersion: String, defaults: UserDefaults) {
        self.defaults = defaults
        self.appVersion = appVersion
        key = "relay.compatibility.\(baseURL.absoluteString)"
    }

    public var minimumVersion: String? { defaults.string(forKey: key + ".minimum") }

    public var requiresUpgrade: Bool {
        if defaults.string(forKey: key + ".refused") == appVersion { return true }
        guard let minimumVersion else { return false }
        return Self.isOlder(appVersion, than: minimumVersion)
    }

    var checked: Bool { state.withLock { $0.checked } }
    var revision: Int { state.withLock { $0.revision } }

    public var shouldShowUpgradeNotice: Bool {
        requiresUpgrade && defaults.string(forKey: key + ".notice") != notice
    }

    public func acknowledgeUpgradeNotice() {
        defaults.set(notice, forKey: key + ".notice")
    }

    private var notice: String {
        let minimum = minimumVersion.flatMap(Self.components).map { $0.map(String.init).joined(separator: ".") } ?? "unsupported"
        return "\(appVersion):\(minimum)"
    }

    func onChange(_ handler: @escaping @Sendable () -> Void) {
        state.withLock { $0.changed = handler }
    }

    func record(minimumVersion: String?, refused: Bool = false, ifUnchanged revision: Int? = nil) {
        let handler = state.withLock { state -> (@Sendable () -> Void)? in
            guard revision == nil || revision == state.revision else { return nil }
            let wasBlocked = requiresUpgrade
            let previous = self.minimumVersion
            defaults.set(minimumVersion, forKey: key + ".minimum")
            defaults.set(refused ? appVersion : nil, forKey: key + ".refused")
            if !requiresUpgrade { defaults.removeObject(forKey: key + ".notice") }
            state.checked = true
            state.revision += 1
            return previous != minimumVersion || wasBlocked != requiresUpgrade ? state.changed : nil
        }
        handler?()
    }

    static func components(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        let numbers = parts.compactMap { part -> Int? in
            guard (1...6).contains(part.count), part.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(part)
        }
        guard numbers.count == parts.count else { return nil }
        return numbers + Array(repeating: 0, count: 3 - numbers.count)
    }

    private static func isOlder(_ version: String, than minimum: String) -> Bool {
        guard let current = components(version), let minimum = components(minimum) else { return true }
        return zip(current, minimum).first(where: { $0 != $1 }).map { $0 < $1 } ?? false
    }
}

actor CompatibilityCheck {
    private var inFlight: Task<Void, Error>?

    func run(_ check: @escaping @Sendable () async throws -> Void) async throws {
        if let inFlight { return try await inFlight.value }
        let task = Task { try await check() }
        inFlight = task
        defer { inFlight = nil }
        try await task.value
    }
}
