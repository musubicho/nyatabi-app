import Foundation
import Synchronization

// Staging, publishing, retention, snapshot deletion and each migration step take turns, so retention never removes a
// file another task has just written but not yet listed in a snapshot.
final class BackupLock: Sendable {
    static let shared = BackupLock()
    private let state = Mutex<(held: Bool, waiting: [CheckedContinuation<Void, Never>])>((false, []))

    func withLock<T>(isolation: isolated (any Actor)? = #isolation, _ body: () async throws -> T) async rethrows -> T {
        await acquire()
        defer { release() }
        return try await body()
    }

    private func acquire() async {
        await withCheckedContinuation { continuation in
            let ready = state.withLock { state in
                if state.held { state.waiting.append(continuation); return false }
                state.held = true
                return true
            }
            if ready { continuation.resume() }
        }
    }

    private func release() {
        let next = state.withLock { state -> CheckedContinuation<Void, Never>? in
            guard !state.waiting.isEmpty else { state.held = false; return nil }
            return state.waiting.removeFirst()
        }
        next?.resume()
    }
}
