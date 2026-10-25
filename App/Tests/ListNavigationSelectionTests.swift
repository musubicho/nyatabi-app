import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit
import XCTest
@testable import Nyatabi

@MainActor
final class ListNavigationSelectionTests: XCTestCase {
    private var window: UIWindow?
    private var navigation: UINavigationController!
    private let first = IndexPath(item: 0, section: 0)

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        navigation = nil
    }

    func testInsightRowRemainsSelectedUntilReturning() async throws {
        let detail = UIViewController()
        let screen = insights { _ in detail }
        let list = try await show(screen)

        tap(first, in: list)

        XCTAssertTrue(navigation.topViewController === detail)
        XCTAssertEqual(list.indexPathsForSelectedItems, [first])
        await returnToRoot()
        XCTAssertTrue(list.indexPathsForSelectedItems?.isEmpty ?? true)
    }

    func testInsightRowClearsSelectionWhenItsDestinationIsUnavailable() async throws {
        let list = try await show(insights { _ in nil })

        tap(first, in: list)

        XCTAssertEqual(navigation.viewControllers.count, 1)
        XCTAssertTrue(list.indexPathsForSelectedItems?.isEmpty ?? true)
    }

    func testChatRowRemainsSelectedUntilReturning() async throws {
        try seedChat()
        let list = try await show(ChatsViewController())
        XCTAssertNotNil(list.cellForItem(at: first))

        tap(first, in: list)

        XCTAssertTrue(navigation.topViewController is ChatViewController)
        XCTAssertEqual(list.indexPathsForSelectedItems, [first])
        await returnToRoot()
        XCTAssertTrue(list.indexPathsForSelectedItems?.isEmpty ?? true)
    }

    func testGroupMemoryRowRemainsSelectedUntilReturning() async throws {
        let store = AppServices.store
        try store.setBillingAccess(proExpiresAt: .distantFuture)
        let ledger = try store.createLedger(name: "Selection", currency: "JPY", startsOn: "2026-10-01", endsOn: "2026-10-05", myName: "Me").ledger
        try store.markShared(ledgerId: ledger.id)
        try store.markGroupShared(ledgerId: ledger.id)
        let companion = try store.addParticipant(ledgerId: ledger.id, name: "Companion")
        try await store.writer.write { db in
            try Member(id: EntityID(), ledgerId: ledger.id, participantId: companion.id, actorId: EntityID(), role: .editor,
                       createdAt: .now, updatedAt: .now, version: 1, createdBy: AppServices.actorId, updatedBy: AppServices.actorId).insert(db)
        }
        let screen = LedgerSettingsViewController(ledgerId: ledger.id)
        let list = try await show(screen)
        let path = try XCTUnwrap(screen.dataSource.indexPath(for: .groupMemory))

        tap(path, in: list)

        XCTAssertTrue(navigation.topViewController is GroupAgentMemoryViewController)
        XCTAssertEqual(list.indexPathsForSelectedItems, [path])
        await returnToRoot()
        XCTAssertTrue(list.indexPathsForSelectedItems?.isEmpty ?? true)
    }

    func testChatSelectionChangesItsVisibleBackground() async throws {
        try seedChat()
        let list = try await show(ChatsViewController())
        try await assertFeedback(in: list)
    }

    func testSettlementPickerClearsSelectionWithoutWaitingForNavigation() async throws {
        let store = AppServices.store
        try store.setBillingAccess(proExpiresAt: .distantFuture)
        let ledger = try store.createLedger(name: "Currency selection", currency: "JPY", myName: "Me").ledger
        let screen = LedgerSettingsViewController(ledgerId: ledger.id)
        let list = try await show(screen)
        let path = try XCTUnwrap(screen.dataSource.indexPath(for: .settlement))

        tap(path, in: list)
        await settle()

        XCTAssertNotNil(screen.presentedViewController)
        XCTAssertTrue(list.indexPathsForSelectedItems?.isEmpty ?? true)
        screen.dismiss(animated: false)
    }

    func testInsightSelectionChangesItsVisibleBackground() async throws {
        let list = try await show(insights { _ in UIViewController() })
        try await assertFeedback(in: list)
    }

    func testInsightSummaryRowsDoNotShowPressedFeedback() async throws {
        let screen = FootprintInsightsListViewController(title: "Place types", rows: [
            .init(id: "parks", title: "Parks", subtitle: nil, value: "3", symbol: nil, target: nil),
        ])
        let list = try await show(screen)
        let cell = try XCTUnwrap(list.cellForItem(at: first))
        let idle = try XCTUnwrap(cell.backgroundConfiguration).resolvedBackgroundColor(for: cell.tintColor)

        cell.isHighlighted = true
        await settle()

        XCTAssertEqual(try XCTUnwrap(cell.backgroundConfiguration).resolvedBackgroundColor(for: cell.tintColor), idle)
    }

    private func seedChat() throws {
        let conversation = try AppServices.store.openConversation(scope: .home)
        let turn = try AppServices.store.appendUserTurn(conversationId: conversation.id, text: "Selection fixture")
        try AppServices.store.updateAssistantTurn(messageId: turn.assistant.id, text: "Ready", status: .complete)
    }

    private func insights(open: @escaping (FootprintInsightsListViewController.Target) -> UIViewController?) -> FootprintInsightsListViewController {
        FootprintInsightsListViewController(title: "Countries", rows: [
            .init(id: "japan", title: "Japan", subtitle: nil, value: "1", symbol: nil, target: .country("JP")),
        ], open: open)
    }

    private func show(_ screen: UIViewController) async throws -> UICollectionView {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        navigation = UINavigationController(rootViewController: screen)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        self.window = window
        await settle()
        return try XCTUnwrap(descendants(of: screen.view).compactMap { $0 as? UICollectionView }.first)
    }

    private func descendants(of view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants(of: $0) }
    }

    private func tap(_ path: IndexPath, in list: UICollectionView) {
        list.selectItem(at: path, animated: false, scrollPosition: [])
        list.delegate?.collectionView?(list, didSelectItemAt: path)
    }

    private func returnToRoot() async {
        await settle()
        navigation.popToRootViewController(animated: false)
        await settle()
    }

    private func settle() async {
        window?.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(100))
    }

    private func assertFeedback(in list: UICollectionView) async throws {
        let cell = try XCTUnwrap(list.cellForItem(at: first))
        for style in [UIUserInterfaceStyle.light, .dark] {
            window?.overrideUserInterfaceStyle = style
            cell.traitOverrides.userInterfaceStyle = style
            list.deselectItem(at: first, animated: false)
            await settle()
            let traits = UITraitCollection(userInterfaceStyle: style)
            let idle = try XCTUnwrap(cell.backgroundConfiguration).resolvedBackgroundColor(for: cell.tintColor).resolvedColor(with: traits)
            list.selectItem(at: first, animated: false, scrollPosition: [])
            await settle()
            let selected = try XCTUnwrap(cell.backgroundConfiguration).resolvedBackgroundColor(for: cell.tintColor).resolvedColor(with: traits)
            XCTAssertNotEqual(selected, idle, "Selection must change the visible background")
            if let window {
                let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let attachment = XCTAttachment(image: image)
                attachment.name = "Selected row - \(style == .dark ? "dark" : "light")"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }
}
