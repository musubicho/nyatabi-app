import GRDB
import LedgerDomain
import UIKit
import XCTest
@testable import Nyatabi

@MainActor
final class SpreadRoutingTests: XCTestCase {
    private let landscape = CGSize(width: 951, height: 669)
    private let portrait = CGSize(width: 669, height: 951)
    private var window: UIWindow?
    private var navigation = NavigationController()
    private var home = HomeViewController()
    private var ledger: Ledger?
    private var aiWasEnabled = true

    override func setUp() async throws {
        try XCTSkipUnless(SpreadArrangement.isAvailable)
        aiWasEnabled = AIPreference.shared.isEnabled
        ledger = try await AppServices.store.writer.read { try Ledger.filter(Column("deletedAt") == nil).fetchOne($0) }
            ?? AppServices.store.createLedger(name: "Spread", currency: "JPY", myName: "Me").ledger
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: landscape)
        navigation = NavigationController(rootViewController: home)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        self.window = window
        await settle()
        navigation.spreads = true
        navigation.updateSpread(for: landscape)
        await settle()
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        AIPreference.shared.isEnabled = aiWasEnabled
    }

    private func settle() async {
        window?.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(150))
    }

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = Date.now.addingTimeInterval(3)
        while !condition(), Date.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
    }

    private var topSpread: SpreadViewController? { navigation.topViewController as? SpreadViewController }

    private func requireBothPages() throws {
        try XCTSkipUnless(topSpread?.right.view.window != nil, "This display shows one page at a time; run on the iPhone Duo")
    }

    func testWidgetOpensItsLedgerWhileHomeIsSpread() async throws {
        let ledger = try XCTUnwrap(ledger)
        WidgetRoute.open(WidgetLink(.open, ledgerId: ledger.id), in: navigation)
        await settle()
        XCTAssertEqual(navigation.viewControllers.count, 2)
        let page = try XCTUnwrap(topSpread?.leftRoot as? LedgerViewController)
        XCTAssertEqual(page.ledger.id, ledger.id)
        XCTAssertTrue(navigation.isShowing(page))
        XCTAssertTrue(navigation.rootHome === home)
        XCTAssertTrue((navigation.viewControllers.first as? SpreadViewController)?.leftRoot === home)
    }

    func testGroupChatBesideItsLedgerIsNotDuplicatedAcrossFolds() async throws {
        let ledger = try XCTUnwrap(ledger)
        AIPreference.shared.isEnabled = false
        let chat = GroupChatViewController(ledger: ledger)
        navigation.setViewControllers([home, LedgerViewController(ledger: ledger), chat], animated: false)
        await settle()
        XCTAssertEqual(topSpread?.right.viewControllers, [chat])
        navigation.updateSpread(for: portrait)
        await settle()
        XCTAssertEqual(navigation.viewControllers.count, 3)
        navigation.updateSpread(for: landscape)
        await settle()
        XCTAssertEqual(topSpread?.right.viewControllers, [chat])
    }

    func testGroupChatEntryBesideItsGroupChatKeepsOneGroupChat() async throws {
        let ledger = try XCTUnwrap(ledger)
        AIPreference.shared.isEnabled = false
        let chat = GroupChatViewController(ledger: ledger)
        navigation.setViewControllers([home, LedgerViewController(ledger: ledger), chat], animated: false)
        await settle()
        let spread = try XCTUnwrap(topSpread)
        spread.left.pushViewController(GroupChatViewController(ledger: ledger), animated: false)
        await settle()
        XCTAssertEqual(spread.right.viewControllers, [chat])
    }

    func testHomeComposerHidesWhileAChatIsOnHomesRightPage() async throws {
        try requireBothPages()
        let spread = try XCTUnwrap(topSpread)
        XCTAssertFalse(home.bottomBar.isHidden)
        home.navigationController?.pushViewController(try ChatViewController(scope: .home), animated: false)
        await settle()
        XCTAssertEqual(spread.right.viewControllers.count, 2)
        XCTAssertTrue(home.bottomBar.isHidden)
        spread.right.popToRootPage(animated: false)
        await settle()
        XCTAssertFalse(home.bottomBar.isHidden)
    }

    func testHomeLeavesItsComposerWithTheChatBesideItWhenALedgerCloses() async throws {
        try requireBothPages()
        let ledger = try XCTUnwrap(ledger)
        let chat = try ChatViewController(scope: .home, composer: home.composer)
        home.navigationController?.pushViewController(chat, animated: false)
        await settle()
        XCTAssertTrue(home.composer.isDescendant(of: chat.view))
        navigation.pushViewController(LedgerViewController(ledger: ledger), animated: false)
        await settle()
        navigation.popViewController(animated: false)
        await settle()
        XCTAssertTrue(home.composer.isDescendant(of: chat.view))
        XCTAssertNil(home.composer.onTextChange)
    }

    func testPageOverAMapMovesIntoTheLeadingSheetWhenUnfoldedAndBackWhenFolded() async throws {
        let ledger = try XCTUnwrap(ledger)
        navigation.updateSpread(for: portrait)
        let map = LedgerMapViewController(ledgerId: ledger.id)
        let page = UIViewController()
        navigation.setViewControllers([home, LedgerViewController(ledger: ledger), map, page], animated: false)
        await settle()
        navigation.updateSpread(for: landscape)
        await waitUntil { self.navigation.presentedViewController?.isBeingPresented == false }
        XCTAssertTrue(navigation.topViewController === map)
        XCTAssertEqual((navigation.presentedViewController as? UINavigationController)?.viewControllers, [page])
        navigation.updateSpread(for: portrait)
        await waitUntil { self.navigation.presentedViewController == nil }
        XCTAssertNil(navigation.presentedViewController)
        XCTAssertTrue(navigation.topViewController === page)
    }

    func testLedgerOpenedInsideTheSheetBesideAMapFillsTheSpread() async throws {
        let ledger = try XCTUnwrap(ledger)
        navigation.pushViewController(LedgerMapViewController(ledgerId: ledger.id), animated: false)
        await settle()
        navigation.pushViewController(UIViewController(), animated: false)
        await waitUntil { self.navigation.presentedViewController != nil }
        let sheet = try XCTUnwrap(navigation.presentedViewController as? UINavigationController)
        await waitUntil { !sheet.isBeingPresented }
        sheet.pushViewController(LedgerViewController(ledger: ledger), animated: false)
        await waitUntil { self.topSpread != nil }
        XCTAssertNil(navigation.presentedViewController)
        XCTAssertEqual((topSpread?.leftRoot as? LedgerViewController)?.ledger.id, ledger.id)
    }

    func testTappingTheGroupChatAlreadyOnTheRightPageKeepsIt() async throws {
        let ledger = try XCTUnwrap(ledger)
        AIPreference.shared.isEnabled = true
        navigation.pushViewController(LedgerViewController(ledger: ledger), animated: false)
        await settle()
        let spread = try XCTUnwrap(topSpread)
        let chat = GroupChatViewController(ledger: ledger)
        spread.left.pushViewController(chat, animated: false)
        await settle()
        spread.left.pushViewController(GroupChatViewController(ledger: ledger), animated: false)
        await settle()
        XCTAssertTrue(spread.right.topViewController === chat)
        XCTAssertEqual(spread.right.viewControllers.count, 2)
    }

    func testALedgerChatOpenedFromHomeUnfoldsBesideItsLedger() async throws {
        let ledger = try XCTUnwrap(ledger)
        navigation.updateSpread(for: portrait)
        let chat = try ChatViewController(ledger: ledger)
        navigation.setViewControllers([home, chat], animated: false)
        await settle()
        navigation.updateSpread(for: landscape)
        await settle()
        XCTAssertEqual((topSpread?.leftRoot as? LedgerViewController)?.ledger.id, ledger.id)
        XCTAssertEqual(topSpread?.right.viewControllers, [chat])
    }
}
