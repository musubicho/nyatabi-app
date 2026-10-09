import AppDiagnostics
import Foundation
import LedgerSync
import LedgerPersistence
import Observation
import StoreKit

@MainActor @Observable
final class BillingModel {
    static let shared = BillingModel()
    static let monthlyProductId = "dev.innei.musubicho.pro.monthly"
    static let yearlyProductId = "dev.innei.musubicho.pro.yearly"
    static let productIds = [monthlyProductId, yearlyProductId]
    static let creditProductId = "dev.innei.musubicho.credits.images100"
    static let chatCreditProductId = "dev.innei.musubicho.credits.chat"
    static let allProductIds = [monthlyProductId, yearlyProductId, creditProductId, chatCreditProductId]

    enum PurchaseOutcome: Equatable { case purchased(skipped: Bool), paidNotRecorded, pending, cancelled, failed(String) }

    private(set) var products: [String: Product] = [:]
    private(set) var productsFailed = false
    private(set) var purchasing = false

    private static let cacheKey = "billing.status"
    private(set) var status: BillingStatus? = UserDefaults.standard.data(forKey: cacheKey).flatMap { try? JSONDecoder().decode(BillingStatus.self, from: $0) }
    var message: String?
    var refreshing: Bool { refreshTask != nil }
    private(set) var refreshFailed = false
    private(set) var lastUpdated = UserDefaults.standard.object(forKey: "billing.updatedAt") as? Date
    private var updates: Task<Void, Never>?
    private var refreshTask: (session: String, task: Task<Void, Never>)?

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
        lastUpdated = Date()
        UserDefaults.standard.set(lastUpdated, forKey: "billing.updatedAt")
        refreshFailed = false
        message = nil
    }

    func signedOut() throws {
        if !DeveloperMode.isSandbox { try AppServices.store.setBillingAccess(proExpiresAt: nil) }
        status = nil
        lastUpdated = nil
        refreshFailed = false
        message = nil
        UserDefaults.standard.removeObject(forKey: "billing.updatedAt")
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
        if let pending = refreshTask, pending.session == session { await pending.task.value; return }
        let task = Task { await refreshStatus(session: session) }
        refreshTask = (session, task)
        await task.value
        if refreshTask?.session == session { refreshTask = nil }
    }

    private func refreshStatus(session: String) async {
        guard self.session == session else { return }
        do {
            let current = try await AppServices.relay.billingStatus(sessionToken: session)
            guard self.session == session else { return }
            try remember(current)
        } catch is CancellationError { return }
        catch {
            guard self.session == session else { return }
            refreshFailed = true
            message = NetworkFailure.message(error)
        }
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
            message = NetworkFailure.message(error)
        }
        return nil
    }

    static func incomplete(_ ids: some Collection<String>) -> Bool {
        !Set(allProductIds).isSubset(of: Set(ids))
    }

    func loadProducts() async {
        guard Self.incomplete(products.keys) else { return }
        productsFailed = false
        let trace = NetworkDiagnostics.Request("storekit.products")
        await NetworkDiagnostics.shared.record(trace, phase: "started")
        do {
            products = Dictionary(uniqueKeysWithValues: try await Product.products(for: Self.allProductIds).map { ($0.id, $0) })
            productsFailed = Self.incomplete(products.keys)
            await NetworkDiagnostics.shared.record(trace, phase: productsFailed ? "incomplete" : "completed")
        } catch {
            await NetworkDiagnostics.shared.record(trace, phase: "failed", error: error)
            productsFailed = true
        }
    }

    func purchase(_ product: Product) async -> PurchaseOutcome {
        guard !purchasing else { return .cancelled }
        purchasing = true
        defer { purchasing = false }
        if status == nil { await refresh() }
        guard let token = status?.appAccountToken else { return .failed(message ?? String(localized: "Couldn't reach Nyatabi. Try again in a moment.")) }
        return await perform(product, token: token)
    }

    func purchase(_ product: Product, token: UUID) async -> PurchaseOutcome {
        guard !purchasing else { return .cancelled }
        purchasing = true
        defer { purchasing = false }
        return await perform(product, token: token)
    }

    private func perform(_ product: Product, token: UUID) async -> PurchaseOutcome {
        let trace = NetworkDiagnostics.Request("storekit.purchase")
        await NetworkDiagnostics.shared.record(trace, phase: "started")
        do {
            let result = try await product.purchase(options: [.appAccountToken(token)])
            await NetworkDiagnostics.shared.record(trace, phase: "completed")
            switch result {
            case .success(let result):
                guard case .verified = result else { return .failed(String(localized: "Apple couldn't verify this purchase.")) }
                guard let recorded = await record(result) else { return .paidNotRecorded }
                return .purchased(skipped: recorded.sandboxPurchaseSkipped)
            case .pending:
                return .pending
            case .userCancelled:
                return .cancelled
            @unknown default:
                return .cancelled
            }
        } catch {
            await NetworkDiagnostics.shared.record(trace, phase: "failed", error: error)
            return .failed(NetworkFailure.message(error))
        }
    }

    func restore() async {
        do { try await NetworkDiagnostics.measure("storekit.restore") { try await AppStore.sync() } } catch { return message = NetworkFailure.message(error) }
        var failure: String?
        for await result in Transaction.all {
            if await record(result) == nil { failure = message }
        }
        await refresh()
        if let failure { message = failure }
    }
}
