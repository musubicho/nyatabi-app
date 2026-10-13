import LedgerSync
import StoreKit
import StoreKitTest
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

    private func loaded() async -> BillingModel {
        let model = BillingModel()
        await model.loadProducts()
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
        XCTAssertEqual(ProPlan.offered(subscribed: false, lifetime: false), [.yearly, .monthly, .lifetime])
        XCTAssertEqual(ProPlan.offered(subscribed: true, lifetime: false), [.lifetime])
        XCTAssertEqual(ProPlan.offered(subscribed: false, lifetime: true), [.yearly, .monthly])
        XCTAssertEqual(ProPlan.offered(subscribed: true, lifetime: true), [])
    }

    func testPointsNeededCoverTheHoldAndARefilledAllowance() throws {
        XCTAssertEqual(BillingStatus.pointsNeeded(photos: 0), 15)
        XCTAssertEqual(BillingStatus.pointsNeeded(photos: 2), 31)
        let json = #"{"plan":"pro","subscribed":true,"lifetime":false,"resetsAt":1000,"appAccountToken":"00000000-0000-0000-0000-000000000001","points":{"available":10,"allowance":{"limit":1500,"used":1500,"remaining":0,"resetsAt":1000},"gifted":0,"purchased":10}}"#
        let status = try JSONDecoder().decode(BillingStatus.self, from: Data(json.utf8))
        XCTAssertEqual(status.availablePoints(at: Date(timeIntervalSince1970: 0)), 10)
        XCTAssertEqual(status.availablePoints(at: Date(timeIntervalSince1970: 2)), 1510)
    }

    func testCatalogOpensEveryEntry() {
        let pages = PaywallCatalog.entries.compactMap { PaywallCatalog.sheet($0.id)?.context.page }
        XCTAssertEqual(pages, [.pro, .points, .points, .points, .pro, .pro, .pro, .pro, .pro, .pro, .pro])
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
