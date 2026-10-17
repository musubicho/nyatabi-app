import AppDiagnostics
import Foundation
import LedgerSync
import LedgerPersistence
import Observation
import StoreKit

@MainActor @Observable
final class BillingModel {
    static let shared = BillingModel()
    nonisolated static let weeklyProductId = "dev.innei.musubicho.pro.weekly"
    nonisolated static let monthlyProductId = "dev.innei.musubicho.pro.monthly"
    nonisolated static let yearlyProductId = "dev.innei.musubicho.pro.yearly"
    nonisolated static let productIds = [weeklyProductId, monthlyProductId, yearlyProductId]
    nonisolated static let lifetimeProductId = "dev.innei.musubicho.pro.lifetime"
    nonisolated static let localProductId = "dev.innei.musubicho.pro.local"
    nonisolated static let appProductIds = [localProductId, lifetimeProductId]
    nonisolated static let smallPackProductId = "dev.innei.musubicho.points.500"
    nonisolated static let largePackProductId = "dev.innei.musubicho.points.1500"
    nonisolated static let allProductIds = productIds + [localProductId, lifetimeProductId, smallPackProductId, largePackProductId]

    enum PurchaseOutcome: Equatable { case purchased(skipped: Bool), paidNotRecorded, pending, cancelled, failed(String) }

    private(set) var products: [String: Product] = [:]
    private(set) var productsFailed = false
    private(set) var purchasing = false

    private static let cacheKey = "billing.status"
    private static let appOwnershipKey = "billing.appProducts"
    private(set) var ownedAppProducts = (UserDefaults.standard.dictionary(forKey: appOwnershipKey) as? [String: UInt64] ?? [:])
        .filter { appProductIds.contains($0.key) }
    var ownsApp: Bool { !ownedAppProducts.isEmpty }
    private(set) var status: BillingStatus? = UserDefaults.standard.data(forKey: cacheKey).flatMap { try? JSONDecoder().decode(BillingStatus.self, from: $0) }
    var message: String?
    var refreshing: Bool { refreshTask != nil }
    private(set) var refreshFailed = false
    private(set) var lastUpdated = UserDefaults.standard.object(forKey: "billing.updatedAt") as? Date
    private var updates: Task<Void, Never>?
    private var refreshTask: (session: String, task: Task<Void, Never>)?
    @ObservationIgnored private var accessReadFailed = false

    isolated deinit { updates?.cancel() }

    var isPro: Bool {
        #if QA
        return true
        #else
        if DeveloperMode.isSandbox { return true }
        guard ownsApp || hasSubscription else { return false }
        do { return try AppServices.store.hasProAccess() } catch {
            if !accessReadFailed {
                accessReadFailed = true
                Task { await NetworkDiagnostics.shared.record(.init("billing.access.read"), phase: "failed", error: error) }
            }
            return false
        }
        #endif
    }

    var hasSubscription: Bool { session != nil && status?.hasSubscription == true }
    var hasCloudPro: Bool { DeveloperMode.isSandbox || hasSubscription }

    func stillWanted(_ productId: String) -> Bool {
        Self.stillWanted(productId, subscribed: hasSubscription, lifetime: ownsApp)
    }

    nonisolated static func stillWanted(_ productId: String, subscribed: Bool, lifetime: Bool) -> Bool {
        switch productId {
        case localProductId, lifetimeProductId: !lifetime
        case let id where productIds.contains(id): !subscribed
        default: true
        }
    }

    func reapplyAccess() throws {
        try AppServices.store.setBillingAccess(proExpiresAt: session == nil ? nil : status?.proExpiresAt, lifetime: ownsApp)
    }

    private func reapplyAccessRecordingFailure() {
        guard !DeveloperMode.isSandbox else { return }
        do { try reapplyAccess() } catch {
            Task { await NetworkDiagnostics.shared.record(.init("billing.access.write"), phase: "failed", error: error) }
        }
    }

    private func remember(_ status: BillingStatus) throws {
        try AppServices.store.setBillingAccess(proExpiresAt: status.proExpiresAt, lifetime: ownsApp)
        UserDefaults.standard.set(try JSONEncoder().encode(status), forKey: Self.cacheKey)
        self.status = status
        lastUpdated = Date()
        UserDefaults.standard.set(lastUpdated, forKey: "billing.updatedAt")
        refreshFailed = false
        message = nil
    }

    func signedOut() throws {
        if !DeveloperMode.isSandbox { try AppServices.store.setBillingAccess(proExpiresAt: nil, lifetime: ownsApp) }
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
        reapplyAccessRecordingFailure()
        updates = Task { [weak self] in
            await self?.refreshAppOwnership()
            for await result in Transaction.updates { await self?.record(result) }
        }
    }

    func refreshAppOwnership() async {
        var owned: [String: UInt64] = [:]
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, Self.appProductIds.contains(transaction.productID), transaction.revocationDate == nil {
                owned[transaction.productID] = transaction.originalID
            }
        }
        rememberAppOwnership(owned)
    }

    private func rememberAppOwnership(_ owned: [String: UInt64]) {
        ownedAppProducts = owned
        UserDefaults.standard.set(owned, forKey: Self.appOwnershipKey)
        reapplyAccessRecordingFailure()
    }

    private func rememberAppPurchase(_ transaction: Transaction) {
        var owned = ownedAppProducts
        if transaction.revocationDate == nil { owned[transaction.productID] = transaction.originalID }
        else if owned[transaction.productID] == transaction.originalID { owned.removeValue(forKey: transaction.productID) }
        rememberAppOwnership(owned)
    }

    func refresh() async {
        guard !DeveloperMode.isSandbox else { return }
        await refreshAppOwnership()
        guard !AppServices.relay.compatibility.requiresUpgrade else { return }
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
            await NetworkDiagnostics.shared.record(.init("billing.status"), phase: "failed", error: error)
            guard self.session == session else { return }
            refreshFailed = true
            message = NetworkFailure.message(error)
        }
        for await result in Transaction.unfinished { await record(result) }
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, Self.appProductIds.contains(transaction.productID) { await record(result) }
        }
    }

    @discardableResult
    func record(_ result: VerificationResult<Transaction>) async -> BillingTransactionResult? {
        var localOnly = false
        if case .verified(let transaction) = result, Self.appProductIds.contains(transaction.productID) {
            rememberAppPurchase(transaction)
            localOnly = transaction.productID == Self.localProductId
            if localOnly { await transaction.finish() }
        }
        guard !DeveloperMode.isSandbox, !AppServices.relay.compatibility.requiresUpgrade, let session else { return nil }
        do {
            let current = try await AppServices.relay.recordTransaction(sessionToken: session, signedTransaction: result.jwsRepresentation)
            guard self.session == session else { return nil }
            try remember(current.status)
            if case .verified(let transaction) = result { await transaction.finish() }
            return current
        } catch RelayError.rejected(409, _) {
            await NetworkDiagnostics.shared.record(.init("billing.record"), phase: "conflict")
            if !localOnly { message = String(localized: "This purchase already belongs to another Nyatabi account.") }
        } catch {
            await NetworkDiagnostics.shared.record(.init("billing.record"), phase: "failed", error: error)
            if !localOnly { message = NetworkFailure.message(error) }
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
        if product.id == Self.localProductId { return await perform(product, token: status?.appAccountToken) }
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

    private func perform(_ product: Product, token: UUID?) async -> PurchaseOutcome {
        if !Self.appProductIds.contains(product.id), AppServices.relay.compatibility.requiresUpgrade {
            return .failed(String(localized: "Update Nyatabi to use this online feature."))
        }
        let trace = NetworkDiagnostics.Request("storekit.purchase")
        await NetworkDiagnostics.shared.record(trace, phase: "started")
        do {
            let options: Set<Product.PurchaseOption> = token.map { [.appAccountToken($0)] } ?? []
            let result = try await product.purchase(options: options)
            await NetworkDiagnostics.shared.record(trace, phase: "completed")
            switch result {
            case .success(let result):
                if case .unverified(_, let error) = result {
                    await NetworkDiagnostics.shared.record(.init("storekit.verify"), phase: "failed", error: error)
                }
                guard case .verified(let transaction) = result else { return .failed(String(localized: "Apple couldn't verify this purchase.")) }
                if product.id == Self.localProductId {
                    rememberAppPurchase(transaction)
                    await transaction.finish()
                    return .purchased(skipped: false)
                }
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
        await refreshAppOwnership()
        var failure: String?
        for await result in Transaction.all {
            if await record(result) == nil { failure = message }
        }
        await refresh()
        if let failure { message = failure }
    }
}

extension BillingStatus {
    var hasSubscription: Bool { (proExpiresAt ?? .distantPast) > Date() }
    static func pointsNeeded(photos: Int) -> Int { 15 + 8 * photos }

    func availablePoints(at now: Date = Date()) -> Int {
        guard let allowance = points.allowance, allowance.resetsAt <= now else { return points.available }
        return points.available + allowance.used
    }
}
