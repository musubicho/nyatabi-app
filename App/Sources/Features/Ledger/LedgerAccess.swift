import LedgerDomain
import LocalAuthentication
import Observation
import UIKit

@MainActor @Observable
final class LedgerAccess {
    static let shared = LedgerAccess()
    static let changed = Notification.Name("ledgerAccessChanged")

    private(set) var protectedIds: Set<EntityID>
    private(set) var unlockedIds: Set<EntityID> = []
    private(set) var authenticating = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var context: LAContext?
    @ObservationIgnored private var authentication: Task<Bool, Error>?
    @ObservationIgnored private var authenticationId = 0
    @ObservationIgnored private let authenticate: (@MainActor () async throws -> Bool)?
    @ObservationIgnored private let save: (Set<EntityID>) -> Void
    @ObservationIgnored private let updatePrivacy: (Set<String>) async throws -> Void

    init(protectedIds: Set<EntityID> = Set(LedgerLockPreferences.ids.compactMap(EntityID.init)),
         authenticate: (@MainActor () async throws -> Bool)? = nil,
         save: @escaping (Set<EntityID>) -> Void = { LedgerLockPreferences.save(Set($0.map(\.description))) },
         updatePrivacy: @escaping (Set<String>) async throws -> Void = { try await PushNotifications.shared.updatePrivacy($0) }) {
        self.protectedIds = protectedIds
        self.authenticate = authenticate
        self.save = save
        self.updatePrivacy = updatePrivacy
    }

    #if DEBUG
    static var debugAuthenticate: (@MainActor () async throws -> Bool)?

    func debugProtect(_ id: EntityID) {
        protectedIds.insert(id)
        notify()
    }
    #endif

    var lockedIds: Set<EntityID> { protectedIds.subtracting(unlockedIds) }
    func isLocked(_ id: EntityID) -> Bool { lockedIds.contains(id) }

    func unlock(_ ids: Set<EntityID>, force: Bool = false) async throws -> Bool {
        guard force || !ids.isDisjoint(with: lockedIds) else { return true }
        let session = generation
        if authentication == nil {
            authenticationId += 1
            authenticating = true
            authentication = Task { [self] in
                if let authenticate { return try await authenticate() }
                #if DEBUG
                if let authenticate = Self.debugAuthenticate { return try await authenticate() }
                #endif
                let context = LAContext()
                self.context = context
                var error: NSError?
                guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
                    throw error ?? LAError(.passcodeNotSet)
                }
                return try await context.evaluatePolicy(.deviceOwnerAuthentication,
                    localizedReason: String(localized: "Unlock this ledger with Face ID or your device passcode."))
            }
        }
        let attempt = authenticationId
        defer {
            if session == generation, attempt == authenticationId { authentication = nil; context = nil; authenticating = false }
        }
        guard let pending = authentication, try await pending.value, session == generation else { return false }
        unlockedIds.formUnion(ids.intersection(protectedIds))
        notify()
        return true
    }

    func setProtected(_ enabled: Bool, for id: EntityID) async throws -> Bool {
        let session = generation
        guard try await unlock([id], force: true) else { return false }
        let previous = protectedIds
        var next = protectedIds
        if enabled { next.insert(id) } else { next.remove(id) }
        guard session == generation else { return false }
        protectedIds = next
        if enabled { unlockedIds.insert(id) } else { unlockedIds.remove(id) }
        save(protectedIds)
        do {
            if enabled { try await updatePrivacy(Set(next.map(\.description))) }
        } catch {
            if !previous.contains(id) { protectedIds.remove(id); unlockedIds.remove(id) }
            save(protectedIds)
            notify()
            throw error
        }
        notify()
        Toast.clear()
        Task { await PushNotifications.shared.refresh() }
        return true
    }

    func lockAll() {
        generation += 1
        context?.invalidate()
        authentication?.cancel()
        authentication = nil
        context = nil
        authenticating = false
        unlockedIds.removeAll()
        Toast.clear()
        notify()
    }

    func require(_ ids: Set<EntityID>) async -> Bool {
        do { return try await unlock(ids) }
        catch let error as LAError where [.userCancel, .systemCancel, .appCancel].contains(error.code) { return false }
        catch {
            Toast.show(String(localized: "Couldn't unlock the ledger"), detail: String(localized: "Use Face ID or your device passcode to try again."))
            return false
        }
    }

    private func notify() { NotificationCenter.default.post(name: Self.changed, object: self) }
}
