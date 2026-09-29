import Foundation
import LedgerSync
import Observation
import StoreKit

@MainActor @Observable
final class BillingModel {
    static let shared = BillingModel()
    static let productIds = ["dev.innei.musubicho.pro.monthly", "dev.innei.musubicho.pro.yearly"]

    private(set) var status: BillingStatus?
    var message: String?
    private var updates: Task<Void, Never>?

    var isPro: Bool { status?.plan == .pro }

    private var session: String? {
        Keychain.read(account: AccountModel.sessionKey).flatMap { $0.isEmpty ? nil : $0 }
    }

    func start() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates { await self?.record(result) }
        }
    }

    func refresh() async {
        guard let session else { return status = nil }
        do { status = try await AppServices.relay.billingStatus(sessionToken: session) } catch { message = error.localizedDescription }
        for await result in Transaction.unfinished { await record(result) }
    }

    func record(_ result: VerificationResult<Transaction>) async {
        guard let session else { return }
        do {
            status = try await AppServices.relay.recordTransaction(sessionToken: session, signedTransaction: result.jwsRepresentation)
            message = nil
            if case .verified(let transaction) = result { await transaction.finish() }
        } catch RelayError.rejected(409, _) {
            message = "这个订阅已属于另一个 Musubicho 账号。"
        } catch {
            message = error.localizedDescription
        }
    }

    func restore() async {
        do { try await AppStore.sync() } catch { return message = error.localizedDescription }
        for await result in Transaction.currentEntitlements { await record(result) }
        await refresh()
    }
}
