import Foundation

public enum FootprintGeocodingError: Error { case throttled, unavailable }

public actor FootprintGeocodingQueue<Value: Sendable> {
    public typealias Lookup = @Sendable () async throws -> Value?
    private struct Cached {
        var value: Value?
        var expires: TimeInterval
    }

    private let interval: TimeInterval
    private let now: @Sendable () -> TimeInterval
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    private var cache: [String: Cached] = [:]
    private var pending: [String: Task<Value?, Never>] = [:]
    private var tail: Task<Void, Never>?
    private var tailID = UUID()
    private var lastStarted: TimeInterval?
    private var pausedUntil: TimeInterval = 0
    private var throttles = 0

    public init(interval: TimeInterval = 2,
                now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.interval = interval
        self.now = now
        self.sleep = sleep
    }

    public func resolve(key: String, local: @escaping Lookup, fallback: @escaping Lookup) async -> Value? {
        if let cached = cache[key], cached.expires > now() { return cached.value }
        if let task = pending[key] { return await task.value }
        guard pending.count < 64 else { return nil }
        let previous = tail, id = UUID()
        let task = Task { [self] in
            await previous?.value
            let value = await perform(local: local, fallback: fallback)
            if cache.count >= 1_000, let key = cache.keys.first { cache.removeValue(forKey: key) }
            cache[key] = Cached(value: value, expires: now() + (value == nil ? 600 : 86_400))
            pending.removeValue(forKey: key)
            if tailID == id { tail = nil }
            return value
        }
        pending[key] = task
        tailID = id
        tail = Task { _ = await task.value }
        return await task.value
    }

    public func retryFailures() {
        cache = cache.filter { $0.value.value != nil }
    }

    private func perform(local: Lookup, fallback: Lookup) async -> Value? {
        if now() >= pausedUntil {
            do {
                if let lastStarted {
                    let wait = lastStarted + interval - now()
                    if wait > 0 { try await sleep(wait) }
                }
                lastStarted = now()
                let value = try await local()
                throttles = 0
                if let value { return value }
            } catch FootprintGeocodingError.throttled {
                throttles = min(throttles + 1, 5)
                pausedUntil = now() + min(900, 60 * pow(2, Double(throttles - 1)))
            } catch is CancellationError {
                return nil
            } catch {
                pausedUntil = now() + 30
            }
        }
        return try? await fallback()
    }
}
