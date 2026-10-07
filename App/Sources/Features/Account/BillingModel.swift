import Foundation
import LedgerSync
import LedgerPersistence
import Observation
import StoreKit

@MainActor @Observable
final class BillingModel {
    static let shared = BillingModel()
    static let productIds = ["dev.innei.musubicho.pro.monthly", "dev.innei.musubicho.pro.yearly"]
    static let creditProductId = "dev.innei.musubicho.credits.images100"
    static let chatCreditProductId = "dev.innei.musubicho.credits.chat"

    private static let cacheKey = "billing.status"
    private(set) var status: BillingStatus? = UserDefaults.standard.data(forKey: cacheKey).flatMap { try? JSONDecoder().decode(BillingStatus.self, from: $0) }
    var message: String?
    private var updates: Task<Void, Never>?

    var isPro: Bool {
        if DeveloperMode.isSandbox { return true }
        return session != nil && (status?.proExpiresAt ?? .distantPast) > Date() && ((try? AppServices.store.hasProAccess()) ?? false)
    }

    func reapplyAccess() throws {
        try AppServices.store.setBillingAccess(proExpiresAt: session == nil ? nil : status?.proExpiresAt)
    }

    private func remember(_ status: BillingStatus) throws {
        try AppServices.store.setBillingAccess(proExpiresAt: status.proExpiresAt)
        UserDefaults.standard.set(try JSONEncoder().encode(status), forKey: Self.cacheKey)
        self.status = status
        message = nil
    }

    func signedOut() throws {
        if !DeveloperMode.isSandbox { try AppServices.store.setBillingAccess(proExpiresAt: nil) }
        status = nil
        UserDefaults.standard.removeObject(forKey: Self.cacheKey)
    }

    private var session: String? {
        Keychain.read(account: AccountModel.sessionKey).flatMap { $0.isEmpty ? nil : $0 }
    }

    func start() {
        guard updates == nil else { return }
        if !DeveloperMode.isSandbox { try? reapplyAccess() }
        updates = Task { [weak self] in
            for await result in Transaction.updates { await self?.record(result) }
        }
    }

    func refresh() async {
        guard !DeveloperMode.isSandbox else { return }
        guard let session else { return status = nil }
        do {
            let current = try await AppServices.relay.billingStatus(sessionToken: session)
            guard self.session == session else { return }
            try remember(current)
        } catch { message = error.localizedDescription }
        for await result in Transaction.unfinished { await record(result) }
    }

    @discardableResult
    func record(_ result: VerificationResult<Transaction>) async -> BillingTransactionResult? {
        guard !DeveloperMode.isSandbox, let session else { return nil }
        do {
            let current = try await AppServices.relay.recordTransaction(sessionToken: session, signedTransaction: result.jwsRepresentation)
            guard self.session == session else { return nil }
            try remember(current.status)
            if case .verified(let transaction) = result { await transaction.finish() }
            return current
        } catch RelayError.rejected(409, _) {
            message = String(localized: "This purchase already belongs to another Nyatabi account.")
        } catch {
            message = error.localizedDescription
        }
        return nil
    }

    func restore() async {
        do { try await AppStore.sync() } catch { return message = error.localizedDescription }
        var failure: String?
        for await result in Transaction.all {
            if await record(result) == nil { failure = message }
        }
        await refresh()
        if let failure { message = failure }
    }
}
