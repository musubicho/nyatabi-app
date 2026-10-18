import LedgerDomain
import XCTest
@testable import Nyatabi

final class StackPlanTests: XCTestCase {
    private struct Page: Equatable {
        var name: String
        var role: SpreadRole
    }

    private let trip = EntityID()
    private let other = EntityID()

    private func split(_ pages: [Page]) -> [SpreadGroup<Page>] {
        StackPlan.split(pages) { $0.role }
    }

    private func flatten(_ groups: [SpreadGroup<Page>]) -> [Page] {
        StackPlan.flatten(groups) { $0.role }
    }

    func testHomeAloneIsTheHomeSpread() {
        let home = Page(name: "home", role: .home)
        XCTAssertEqual(split([home]), [SpreadGroup(kind: .home, left: [home], right: [])])
    }

    func testPagesPushedFromHomeGoToHomesRightPage() {
        let home = Page(name: "home", role: .home)
        let chat = Page(name: "home chat", role: .page)
        let done = Page(name: "done", role: .page)
        XCTAssertEqual(split([home, chat, done]), [SpreadGroup(kind: .home, left: [home], right: [chat, done])])
    }

    func testLedgerPagesBeforeItsChatStayLeftAndTheChatStartsTheRightPage() {
        let home = Page(name: "home", role: .home)
        let ledger = Page(name: "ledger", role: .ledger(trip))
        let stats = Page(name: "stats", role: .page)
        let chat = Page(name: "chat", role: .chat(trip))
        let expense = Page(name: "expense", role: .rightPage)
        XCTAssertEqual(split([home, ledger, stats, chat, expense]), [
            SpreadGroup(kind: .home, left: [home], right: []),
            SpreadGroup(kind: .ledger(trip), left: [ledger, stats], right: [chat, expense]),
        ])
    }

    func testARightPageWithoutAChatStillOpensOnTheRight() {
        let home = Page(name: "home", role: .home)
        let ledger = Page(name: "ledger", role: .ledger(trip))
        let receipt = Page(name: "receipt", role: .rightPage)
        let atDate = Page(name: "ledger at date", role: .page)
        XCTAssertEqual(split([home, ledger, receipt, atDate]), [
            SpreadGroup(kind: .home, left: [home], right: []),
            SpreadGroup(kind: .ledger(trip), left: [ledger], right: [receipt, atDate]),
        ])
    }

    func testALedgerChatWithoutItsLedgerPageStartsItsLedgersSpread() {
        let home = Page(name: "home", role: .home)
        let chat = Page(name: "shared import chat", role: .chat(trip))
        XCTAssertEqual(split([home, chat]), [
            SpreadGroup(kind: .home, left: [home], right: []),
            SpreadGroup(kind: .ledger(trip), left: [], right: [chat]),
        ])
        let second = Page(name: "second ledger", role: .ledger(other))
        XCTAssertEqual(split([home, second, chat]).last, SpreadGroup(kind: .ledger(trip), left: [], right: [chat]))
    }

    func testMapsAndOtherLedgersStartTheirOwnSpreads() {
        let home = Page(name: "home", role: .home)
        let ledger = Page(name: "ledger", role: .ledger(trip))
        let map = Page(name: "map", role: .cover)
        let expense = Page(name: "expense from map", role: .page)
        let second = Page(name: "second ledger", role: .ledger(other))
        XCTAssertEqual(split([home, ledger, map, expense, second]), [
            SpreadGroup(kind: .home, left: [home], right: []),
            SpreadGroup(kind: .ledger(trip), left: [ledger], right: []),
            SpreadGroup(kind: .cover, left: [map, expense], right: []),
            SpreadGroup(kind: .ledger(other), left: [second], right: []),
        ])
    }

    func testFlattenFollowsThePhoneOrderAndDropsFillers() {
        let home = Page(name: "home", role: .home)
        let lists = Page(name: "home lists", role: .filler)
        let ledger = Page(name: "ledger", role: .ledger(trip))
        let stats = Page(name: "stats", role: .page)
        let chat = Page(name: "chat", role: .chat(trip))
        let expense = Page(name: "expense", role: .rightPage)
        let placeholder = Page(name: "ai off", role: .filler)
        let map = Page(name: "map", role: .cover)
        XCTAssertEqual(flatten([
            SpreadGroup(kind: .home, left: [home], right: [lists]),
            SpreadGroup(kind: .ledger(trip), left: [ledger, stats], right: [chat, expense]),
            SpreadGroup(kind: .ledger(other), left: [Page(name: "second", role: .ledger(other))], right: [placeholder]),
            SpreadGroup(kind: .cover, left: [map], right: []),
        ]).map(\.name), ["home", "ledger", "stats", "chat", "expense", "second", "map"])
    }

    func testSplitThenFlattenKeepsTheStack() {
        let pages = [
            Page(name: "home", role: .home),
            Page(name: "chats", role: .page),
            Page(name: "ledger", role: .ledger(trip)),
            Page(name: "past days", role: .page),
            Page(name: "chat", role: .chat(trip)),
            Page(name: "group chat", role: .rightPage),
            Page(name: "map", role: .cover),
        ]
        XCTAssertEqual(flatten(split(pages)), pages)
    }
}
