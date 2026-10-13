import LedgerSync
import StoreKit
import StoreKitTest
import XCTest
@testable import Nyatabi

// SKTestSession only reaches the app from a hosted unit test; a UI test runner's session never applies to the app under xcodebuild, so this skips the UI and talks to the relay directly.
@MainActor
final class PaywallRelayTests: XCTestCase {
    func testAnXcodePurchaseIsCreditedByTheLocalRelay() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let relay = env["E2E_RELAY"].flatMap(URL.init(string:)), let token = env["E2E_SESSION"] else {
            throw XCTSkip("Run through scripts/sim-e2e.sh, which starts a relay with BILLING_ACCEPT_XCODE")
        }
        let session = try SKTestSession(configurationFileNamed: "Nyatabi")
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        let client = RelayClient(baseURL: relay, actorId: AppServices.actorId)
        let before = try await client.billingStatus(sessionToken: token)
        let products = try await Product.products(for: [BillingModel.smallPackProductId])
        let product = try XCTUnwrap(products.first)
        guard case .success(let result) = try await product.purchase(options: [.appAccountToken(before.appAccountToken)]) else {
            return XCTFail("the local StoreKit purchase did not complete")
        }
        let recorded = try await client.recordTransaction(sessionToken: token, signedTransaction: result.jwsRepresentation)
        XCTAssertFalse(recorded.sandboxPurchaseSkipped)
        XCTAssertEqual(recorded.status.points.purchased, before.points.purchased + 500)
    }
}
