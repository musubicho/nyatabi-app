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
        let outcome = await model.purchase(try XCTUnwrap(model.products[BillingModel.chatCreditProductId]), token: UUID())
        XCTAssertEqual(outcome, .pending)
        XCTAssertFalse(model.purchasing)
    }

    func testAStoreFailureReportsAnError() async throws {
        session.failTransactionsEnabled = true
        let model = await loaded()
        let outcome = await model.purchase(try XCTUnwrap(model.products[BillingModel.creditProductId]), token: UUID())
        guard case .failed = outcome else { return XCTFail("expected failure, got \(outcome)") }
    }

    func testAPurchaseTheServerCannotRecordStaysUnfinished() async throws {
        let model = await loaded()
        let outcome = await model.purchase(try XCTUnwrap(model.products[BillingModel.chatCreditProductId]), token: UUID())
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
        XCTAssertEqual(PaywallContext.chatQuota(pro: false, resetsAt: nil).page, .chat)
        XCTAssertEqual(PaywallContext.imageQuota(pro: true, resetsAt: nil).page, .images)
        XCTAssertEqual(PaywallContext.settings(.images).page, .images)
        for context in [PaywallContext.ledgerLimit, .export, .backup] { XCTAssertEqual(context.page, .pro) }
    }

    func testASecondTapWhilePurchasingIsIgnored() async throws {
        session.askToBuyEnabled = true
        let model = await loaded()
        let product = try XCTUnwrap(model.products[BillingModel.chatCreditProductId])
        let first = Task { await model.purchase(product, token: UUID()) }
        await Task.yield()
        let second = await model.purchase(product, token: UUID())
        XCTAssertEqual(second, .cancelled)
        let firstOutcome = await first.value
        XCTAssertEqual(firstOutcome, .pending)
    }

    func testAPartialProductLoadCountsAsFailed() {
        XCTAssertTrue(BillingModel.incomplete([BillingModel.monthlyProductId, BillingModel.yearlyProductId, BillingModel.creditProductId]))
        XCTAssertFalse(BillingModel.incomplete(BillingModel.allProductIds))
    }

    func testOnlyAPurchaseThatCoversTheGateContinuesTheCaller() {
        XCTAssertTrue(PaywallContext.export.unlocks(.pro))
        XCTAssertFalse(PaywallContext.export.unlocks(.chat))
        XCTAssertFalse(PaywallContext.ledgerLimit.unlocks(.images))
        XCTAssertTrue(PaywallContext.chatQuota(pro: false, resetsAt: nil).unlocks(.chat))
        XCTAssertTrue(PaywallContext.chatQuota(pro: false, resetsAt: nil).unlocks(.pro))
        XCTAssertFalse(PaywallContext.imageQuota(pro: false, resetsAt: nil).unlocks(.chat))
    }

    func testSigningInToAProAccountDropsTheWaitingSubscription() {
        XCTAssertFalse(PaywallPage.pro.stillWanted(isPro: true))
        XCTAssertTrue(PaywallPage.pro.stillWanted(isPro: false))
        XCTAssertTrue(PaywallPage.chat.stillWanted(isPro: true))
    }

    func testCatalogOpensEveryEntry() {
        let pages = PaywallCatalog.entries.compactMap { PaywallCatalog.sheet($0.id)?.context.page }
        XCTAssertEqual(pages, [.pro, .images, .chat, .chat, .images, .pro, .pro, .pro, .pro, .pro, .pro])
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
        XCTAssertEqual(pending.context, .settings(.chat))
        XCTAssertEqual(pending.preview?.notice?.blocksBuying, false)
        XCTAssertEqual(PaywallCatalog.sheet("open-paywall-state:paid-not-recorded")?.preview?.notice?.blocksBuying, true)
        XCTAssertEqual(PaywallCatalog.sheet("open-paywall-state:stamped")?.preview?.stamped, .pro)
        XCTAssertEqual(PaywallCatalog.sheet("open-paywall-state:active-pro")?.preview?.pro, true)
    }

    func testLobeHubModeHidesTheChatPackCrossSell() {
        XCTAssertNil(PaywallPage.pro.crossSell(lobeHub: true))
        XCTAssertEqual(PaywallPage.pro.crossSell(lobeHub: false), .chat)
        XCTAssertEqual(PaywallPage.images.crossSell(lobeHub: true), .pro)
    }
}
