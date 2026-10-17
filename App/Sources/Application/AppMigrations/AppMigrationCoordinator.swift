import AppDiagnostics
import Foundation
import LedgerSync
import Observation

@MainActor @Observable
final class AppMigrationCoordinator {
    private(set) var states: [AppMigrationState] = []
    @ObservationIgnored private let store: AppMigrationStore
    @ObservationIgnored private let migrations: [any AppMigration]
    @ObservationIgnored private let canRun: @MainActor () -> Bool
    @ObservationIgnored private let announce: @MainActor (AppMigrationState) -> Void
    @ObservationIgnored private var runner: Task<Void, Never>?

    init(store: AppMigrationStore, migrations: [any AppMigration], canRun: @escaping @MainActor () -> Bool,
         announce: @escaping @MainActor (AppMigrationState) -> Void = { _ in }) {
        self.store = store
        self.migrations = migrations
        self.canRun = canRun
        self.announce = announce
    }

    // Repeated launches and foreground events share the running pass instead of starting a second one.
    @discardableResult
    func resume() -> Task<Void, Never> {
        if let runner { return runner }
        let task = Task { await runAll() }
        runner = task
        Task {
            await task.value
            if runner == task { runner = nil }
        }
        return task
    }

    @discardableResult
    func retry(id: String, scope: String) -> Task<Void, Never> {
        let previous = runner
        return Task {
            await previous?.value
            if var state = try? store.state(id: id, scope: scope), state.phase == .failed || state.phase == .waiting {
                state.phase = .pending
                state.attempts = 0
                state.nextAttempt = nil
                state.errorDomain = nil
                state.errorCode = nil
                state.message = nil
                try? store.save(state)
                publish(state)
            }
            await resume().value
        }
    }

    func suspend() {
        runner?.cancel()
    }

    private func runAll() async {
        for migration in migrations {
            guard canRun(), !Task.isCancelled else { return }
            let scopes: [String]
            do { scopes = try await migration.scopes() } catch {
                record("migration.scopes", migration.id, error)
                continue
            }
            for scope in scopes {
                guard canRun(), !Task.isCancelled else { return }
                await run(migration, scope: scope)
            }
        }
    }

    private func run(_ migration: any AppMigration, scope: String) async {
        var state: AppMigrationState
        do {
            state = try store.state(id: migration.id, scope: scope) ?? AppMigrationState(id: migration.id, scope: scope)
        } catch {
            record("migration.state", migration.id, error)
            publish(failed(AppMigrationState(id: migration.id, scope: scope), error))
            return
        }
        switch state.phase {
        case .completed:
            guard await migration.reopens(scope) else { publish(state); return }
            state.phase = .pending
        case .failed: publish(state); return
        case .waiting: if let next = state.nextAttempt, next > Date() { publish(state); return }
        case .pending, .running: break
        }
        state.phase = .running
        guard save(state) else { return }
        let step = AppMigrationStep(state: state, store: store)
        var attempts = state.attempts
        while true {
            do {
                let outcome = try await migration.run(step)
                state = step.state
                if outcome == .completed {
                    state.phase = .completed
                    state.waitReason = nil
                    state.attempts = 0
                    state.nextAttempt = nil
                    _ = save(state)
                    return
                }
                attempts = 0
                state.attempts = 0
                publish(state)
                if Task.isCancelled || !canRun() {
                    state.phase = .pending
                    _ = save(state)
                    return
                }
            } catch RelayError.upgradeRequired {
                state = step.state
                state.phase = .pending
                _ = save(state)
                return
            } catch is CancellationError {
                state = step.state
                state.phase = .pending
                _ = save(state)
                return
            } catch let wait as AppMigrationWait {
                state = step.state
                state.phase = .waiting
                state.waitReason = wait.reason
                state.attempts = attempts + 1
                state.nextAttempt = Date().addingTimeInterval(min(30 * pow(2, Double(state.attempts - 1)), 3_600))
                _ = save(state)
                return
            } catch {
                record("migration.step", migration.id, error)
                _ = save(failed(step.state, error))
                return
            }
        }
    }

    private func failed(_ state: AppMigrationState, _ error: Error) -> AppMigrationState {
        var state = state
        let error = error as NSError
        state.phase = .failed
        state.errorDomain = error.domain
        state.errorCode = error.code
        state.message = error.localizedDescription
        state.updatedAt = Date()
        return state
    }

    private func save(_ state: AppMigrationState) -> Bool {
        var state = state
        let reason = attention(state)
        let announcing = reason != nil && reason != state.notified
        if announcing { state.notified = reason }
        do {
            try store.save(state)
            publish(state)
            if announcing { announce(state) }
            return true
        } catch {
            record("migration.save", state.id, error)
            publish(failed(state, error))
            return false
        }
    }

    // Only problems the user can act on are announced, once per task and reason; waiting for a connection or iCloud is not.
    private func attention(_ state: AppMigrationState) -> String? {
        switch state.phase {
        case .failed: "failed:\(state.errorDomain ?? ""):\(state.errorCode ?? 0)"
        case .waiting where state.waitReason == .space: "waiting:space"
        default: nil
        }
    }

    private func record(_ operation: StaticString, _ id: String, _ error: Error) {
        Task { await NetworkDiagnostics.shared.record(.init(operation, operationID: id), phase: "failed", error: error) }
    }

    private func publish(_ state: AppMigrationState) {
        if let index = states.firstIndex(where: { $0.key == state.key }) { states[index] = state } else { states.append(state) }
    }
}

extension AppMigrationCoordinator {
    static let shared = AppMigrationCoordinator(store: .shared, migrations: [LegacyBackupMigration.live], canRun: {
        !AppServices.needsDataRecovery && !AppServices.isRestoring && !DeveloperMode.isSandbox
    }, announce: { state in
        Toast.show(DataUpdateText.status(state), detail: String(localized: "\(DataUpdateText.title(state)) is paused. Your ledgers still work."),
                   style: .failure, action: String(localized: "View")) { DataUpdatesViewController.open() }
    })
}
