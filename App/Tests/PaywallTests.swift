import LedgerSync
import StoreKit
import StoreKitTest
import SwiftUI
import UIKit
import XCTest
@testable import Nyatabi

@MainActor
final class PaywallTests: XCTestCase {
    private var session: SKTestSession!

    override func setUpWithError() throws {
        session = try SKTestSession(configurationFileNamed: "Nyatabi")
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
    }

    override func tearDown() async throws {
        for await result in Transaction.unfinished {
            if case .verified(let transaction) = result { await transaction.finish() }
        }
        session.clearTransactions()
    }

    func testSignInClosesNestedSheetsBeforeContinuingPurchase() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let presenter = UIViewController()
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let paywall = UINavigationController(rootViewController: UIViewController())
        await withCheckedContinuation { continuation in
            presenter.present(paywall, animated: false) { continuation.resume() }
        }
        let finished = expectation(description: "Login closes before the purchase continues")
        paywall.presentSignIn(style: .full) {
            XCTAssertNil(paywall.presentedViewController)
            XCTAssertNotNil(paywall.presentingViewController)
            finished.fulfill()
        }
        let login = try XCTUnwrap(paywall.presentedViewController as? UIHostingController<LoginView>)
        let ready = expectation(description: "Login presentation finishes")
        if let transition = login.transitionCoordinator {
            transition.animate(alongsideTransition: nil) { _ in ready.fulfill() }
        } else {
            ready.fulfill()
        }
        await fulfillment(of: [ready], timeout: 5)
        let provider = UIViewController()
        await withCheckedContinuation { continuation in
            login.present(provider, animated: false) { continuation.resume() }
        }
        login.rootView.onSignedIn()
        await fulfillment(of: [finished], timeout: 5)
        XCTAssertNil(login.presentingViewController)
        XCTAssertNil(provider.presentingViewController)
    }

    private func loaded() async -> BillingModel {
        try? await AppStore.sync()
        let model = BillingModel()
        await model.loadProducts()
        await model.refreshAppOwnership()
        return model
    }

    func testLoadsEveryPaywallProduct() async {
        let model = await loaded()
        XCTAssertEqual(Set(model.products.keys), Set(BillingModel.allProductIds))
        XCTAssertFalse(model.productsFailed)
    }

    func testAskToBuyLeavesThePurchasePending() async throws {
        session.askToBuyEnabled = true
        let model = await loaded()
        let outcome = await model.purchase(try XCTUnwrap(model.products[BillingModel.smallPackProductId]), token: UUID())
        XCTAssertEqual(outcome, .pending)
        XCTAssertFalse(model.purchasing)
    }

    func testAStoreFailureReportsAnError() async throws {
        session.failTransactionsEnabled = true
        let model = await loaded()
        let outcome = await model.purchase(try XCTUnwrap(model.products[BillingModel.largePackProductId]), token: UUID())
        guard case .failed = outcome else { return XCTFail("expected failure, got \(outcome)") }
    }

    func testAPurchaseTheServerCannotRecordStaysUnfinished() async throws {
        let model = await loaded()
        let outcome = await model.purchase(try XCTUnwrap(model.products[BillingModel.smallPackProductId]), token: UUID())
        XCTAssertEqual(outcome, .paidNotRecorded)
        var unfinished = 0
        for await _ in Transaction.unfinished { unfinished += 1 }
        XCTAssertEqual(unfinished, 1)
    }

    func testAWeeklyPurchaseWaitsForRelayVerification() async throws {
        let model = await loaded()
        let outcome = await model.purchase(try XCTUnwrap(model.products[BillingModel.weeklyProductId]), token: UUID())
        XCTAssertEqual(outcome, .paidNotRecorded)
        XCTAssertFalse(model.hasSubscription)
        var unfinished: [String] = []
        for await result in Transaction.unfinished {
            if case .verified(let transaction) = result { unfinished.append(transaction.productID) }
        }
        XCTAssertEqual(unfinished, [BillingModel.weeklyProductId])
    }

    func testLocalBuyoutWorksWithoutRelayAndSurvivesSignOutAndRelaunch() async throws {
        let model = await loaded()
        let pendingPoints = await model.purchase(try XCTUnwrap(model.products[BillingModel.largePackProductId]), token: UUID())
        XCTAssertEqual(pendingPoints, .paidNotRecorded)
        let outcome = await model.purchase(try XCTUnwrap(model.products[BillingModel.localProductId]))
        XCTAssertEqual(outcome, .purchased(skipped: false))
        XCTAssertTrue(model.ownsApp)
        XCTAssertTrue(model.isPro)
        XCTAssertFalse(model.hasCloudPro)
        try model.signedOut()
        XCTAssertTrue(model.isPro)
        let relaunched = BillingModel()
        XCTAssertTrue(relaunched.isPro)
        // StoreKitTest keeps a stale unfinished snapshot until it synchronizes after finish().
        try await AppStore.sync()
        let deadline = ContinuousClock.now + .seconds(2)
        var unfinished: [String] = []
        repeat {
            unfinished = []
            for await result in Transaction.unfinished {
                if case .verified(let transaction) = result, transaction.productID == BillingModel.localProductId {
                    unfinished.append("id=\(transaction.id), original=\(transaction.originalID), revoked=\(transaction.revocationDate != nil)")
                }
            }
            if unfinished.isEmpty { break }
            try await Task.sleep(for: .milliseconds(20))
        } while ContinuousClock.now < deadline
        XCTAssertTrue(unfinished.isEmpty, "Local purchases must finish; unfinished=\(unfinished)")
    }

    func testAIBundleUnlocksLocalFeaturesWhileItsGiftWaitsForTheRelay() async throws {
        let model = await loaded()
        let outcome = await model.purchase(try XCTUnwrap(model.products[BillingModel.lifetimeProductId]), token: UUID())
        XCTAssertEqual(outcome, .paidNotRecorded)
        XCTAssertTrue(model.isPro)
        XCTAssertFalse(model.hasCloudPro)
        var unfinished = 0
        for await _ in Transaction.unfinished { unfinished += 1 }
        XCTAssertEqual(unfinished, 1)
    }

    func testStoreKitCanFinishAnAccountlessPurchaseWithAnUnfinishedPointPack() async throws {
        let products = try await Product.products(for: [BillingModel.largePackProductId, BillingModel.localProductId])
        let points = try XCTUnwrap(products.first { $0.id == BillingModel.largePackProductId })
        let local = try XCTUnwrap(products.first { $0.id == BillingModel.localProductId })
        _ = try await points.purchase(options: [.appAccountToken(UUID())])
        let result = try await local.purchase()
        guard case .success(.verified(let transaction)) = result else { return XCTFail("No verified local transaction") }
        await transaction.finish()
        try await AppStore.sync()
        let queued = SKPaymentQueue.default().transactions.map { $0.payment.productIdentifier }
        var unfinished: [String] = []
        for await result in Transaction.unfinished {
            if case .verified(let current) = result { unfinished.append(current.productID) }
        }
        XCTAssertFalse(unfinished.contains(BillingModel.localProductId), "StoreKit only; unfinished=\(unfinished), legacy queue=\(queued)")
        XCTAssertTrue(unfinished.contains(BillingModel.largePackProductId), "Undelivered point packs must remain recoverable")
    }

    func testRefundRevokesTheCachedLocalBuyoutWithoutAnAccount() async throws {
        let model = await loaded()
        let transaction = try await session.buyProduct(identifier: BillingModel.localProductId)
        await model.refreshAppOwnership()
        XCTAssertTrue(model.isPro)
        await transaction.finish()
        let refunded = expectation(description: "verified StoreKit refund update")
        let updates = Task {
            for await result in Transaction.updates {
                if case .verified(let current) = result, current.productID == BillingModel.localProductId, current.revocationDate != nil {
                    await model.record(result)
                    refunded.fulfill()
                    break
                }
            }
        }
        defer { updates.cancel() }
        await Task.yield()
        try session.refundTransaction(identifier: UInt(transaction.id))
        await fulfillment(of: [refunded], timeout: 5)
        XCTAssertFalse(model.ownsApp)
        XCTAssertFalse(model.isPro)
        XCTAssertFalse(BillingModel().isPro)
    }

    func testLegalLinksFollowTheAppLanguage() {
        XCTAssertEqual(PaywallLinks.url("terms", language: "zh-Hans").absoluteString, "https://nyatabi.app/zh-Hans/terms")
        XCTAssertEqual(PaywallLinks.url("privacy", language: "ja").absoluteString, "https://nyatabi.app/ja/privacy")
        XCTAssertEqual(PaywallLinks.url("terms", language: "en").absoluteString, "https://nyatabi.app/terms")
        XCTAssertEqual(PaywallLinks.url("privacy", language: "zh-Hant").absoluteString, "https://nyatabi.app/privacy")
    }

    func testEachEntryOpensItsPage() {
        XCTAssertEqual(PaywallContext.pointsQuota(subscribed: false, resetsAt: nil).page, .points)
        XCTAssertEqual(PaywallContext.pointsQuota(subscribed: true, resetsAt: .now).page, .points)
        XCTAssertEqual(PaywallContext.settings(.points).page, .points)
        for context in [PaywallContext.ledgerLimit, .export, .backup] { XCTAssertEqual(context.page, .pro) }
    }

    func testASecondTapWhilePurchasingIsIgnored() async throws {
        session.askToBuyEnabled = true
        let model = await loaded()
        let product = try XCTUnwrap(model.products[BillingModel.smallPackProductId])
        let first = Task { await model.purchase(product, token: UUID()) }
        await Task.yield()
        let second = await model.purchase(product, token: UUID())
        XCTAssertEqual(second, .cancelled)
        let firstOutcome = await first.value
        XCTAssertEqual(firstOutcome, .pending)
    }

    func testAPartialProductLoadCountsAsFailed() {
        XCTAssertTrue(BillingModel.incomplete([BillingModel.monthlyProductId, BillingModel.yearlyProductId, BillingModel.lifetimeProductId]))
        XCTAssertFalse(BillingModel.incomplete(BillingModel.allProductIds))
    }

    func testOnlyAPurchaseThatCoversTheGateContinuesTheCaller() {
        XCTAssertTrue(PaywallContext.export.unlocks(.pro))
        XCTAssertFalse(PaywallContext.export.unlocks(.points))
        XCTAssertFalse(PaywallContext.ledgerLimit.unlocks(.points))
        XCTAssertTrue(PaywallContext.pointsQuota(subscribed: false, resetsAt: nil).unlocks(.points))
        XCTAssertTrue(PaywallContext.pointsQuota(subscribed: false, resetsAt: nil).unlocks(.pro))
    }

    func testSigningInToAProAccountDropsOnlyWhatItAlreadyHas() {
        XCTAssertFalse(BillingModel.stillWanted(BillingModel.yearlyProductId, subscribed: true, lifetime: false))
        XCTAssertTrue(BillingModel.stillWanted(BillingModel.yearlyProductId, subscribed: false, lifetime: false))
        XCTAssertTrue(BillingModel.stillWanted(BillingModel.monthlyProductId, subscribed: false, lifetime: true))
        XCTAssertTrue(BillingModel.stillWanted(BillingModel.lifetimeProductId, subscribed: true, lifetime: false))
        XCTAssertFalse(BillingModel.stillWanted(BillingModel.lifetimeProductId, subscribed: true, lifetime: true))
        XCTAssertTrue(BillingModel.stillWanted(BillingModel.smallPackProductId, subscribed: true, lifetime: true))
    }

    func testProPageOffersOnlyWhatTheAccountLacks() {
        XCTAssertEqual(ProPlan.offered(subscribed: false, lifetime: false), [.yearly, .monthly, .weekly, .local, .lifetime])
        XCTAssertEqual(ProPlan.offered(subscribed: true, lifetime: false), [.local, .lifetime])
        XCTAssertEqual(ProPlan.offered(subscribed: false, lifetime: true), [.yearly, .monthly, .weekly])
        XCTAssertEqual(ProPlan.offered(subscribed: true, lifetime: true), [])
    }

    func testPointsNeededCoverTheHoldAndARefilledAllowance() throws {
        XCTAssertEqual(BillingStatus.pointsNeeded(photos: 0), 15)
        XCTAssertEqual(BillingStatus.pointsNeeded(photos: 2), 31)
        let json = #"{"plan":"pro","subscribed":true,"lifetime":false,"resetsAt":1000,"appAccountToken":"00000000-0000-0000-0000-000000000001","points":{"available":10,"allowance":{"limit":600,"used":600,"remaining":0,"resetsAt":1000},"gifted":0,"purchased":10}}"#
        let status = try JSONDecoder().decode(BillingStatus.self, from: Data(json.utf8))
        XCTAssertEqual(status.availablePoints(at: Date(timeIntervalSince1970: 0)), 10)
        XCTAssertEqual(status.availablePoints(at: Date(timeIntervalSince1970: 2)), 610)
    }

    func testExpiredSubscriptionCannotBorrowLifetimeAccessForOnlineServices() throws {
        let json = #"{"plan":"pro","subscribed":true,"lifetime":true,"proExpiresAt":1000,"resetsAt":1000,"appAccountToken":"00000000-0000-0000-0000-000000000001","points":{"available":100,"allowance":null,"gifted":100,"purchased":0}}"#
        let status = try JSONDecoder().decode(BillingStatus.self, from: Data(json.utf8))
        XCTAssertTrue(status.hasPro)
        XCTAssertFalse(status.hasSubscription)
    }

    func testCatalogOpensEveryEntry() {
        for entry in PaywallCatalog.entries {
            XCTAssertEqual(PaywallCatalog.sheet(entry.id)?.context, entry.context, entry.id)
        }
        XCTAssertEqual(PaywallCatalog.sheet("open-paywall:export")?.context, .export)
        XCTAssertNil(PaywallCatalog.sheet("open-paywall:nope"))
    }

    func testCatalogStatesOverrideOnlyWhatTheyShow() throws {
        XCTAssertEqual(PaywallCatalog.states.count, 6)
        for state in PaywallCatalog.states { XCTAssertNotNil(PaywallCatalog.sheet(state.id)?.preview, state.id) }
        let offline = try XCTUnwrap(PaywallCatalog.sheet("open-paywall-state:offline"))
        XCTAssertEqual(offline.context, .settings(.pro))
        XCTAssertEqual(offline.preview?.offline, true)
        let pending = try XCTUnwrap(PaywallCatalog.sheet("open-paywall-state:pending"))
        XCTAssertEqual(pending.context, .settings(.points))
        XCTAssertEqual(pending.preview?.notice?.blocksBuying, false)
        XCTAssertEqual(PaywallCatalog.sheet("open-paywall-state:paid-not-recorded")?.preview?.notice?.blocksBuying, true)
        XCTAssertEqual(PaywallCatalog.sheet("open-paywall-state:stamped")?.preview?.stamped, .pro)
        XCTAssertEqual(PaywallCatalog.sheet("open-paywall-state:active-pro")?.preview?.pro, true)
    }

    func testLobeHubModeHidesThePointsCrossSell() {
        XCTAssertNil(PaywallPage.pro.crossSell(lobeHub: true))
        XCTAssertEqual(PaywallPage.pro.crossSell(lobeHub: false), .points)
        XCTAssertEqual(PaywallPage.points.crossSell(lobeHub: true), .pro)
    }
}
