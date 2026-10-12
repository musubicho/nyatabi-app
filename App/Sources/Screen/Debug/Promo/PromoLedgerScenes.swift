#if DEBUG
import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

extension PromoScene {
    static let ledgerScenes: [PromoScene] = [ep3Overview, ep3Settle, ep4Sync, ep4Month, ep4Lock]

    static let ep3Overview = PromoScene(id: "ep3-overview", stage: .finished, beat: 6, screen: .trip(.overview)) { director in
        guard let ledger = director.require(director.top as? LedgerViewController, "the finished trip is not on top"),
              let card = await PromoLedger.hero(ledger, director) else { return }
        director.mark("overview-shown")
        director.mark("receipt")
        await director.wait(1.6)
        director.tap(at: CGPoint(x: card.minX + 42, y: card.minY + 45), "stats") { ledger.openStats() }
        guard let stats = await PromoLedger.pushed(LedgerStatsViewController.self, director) else { return }
        await director.wait(0.9)
        director.mark("categories")
        await PromoLedger.scroll(stats.view, by: 330, over: 1.4, director)
        await director.wait(1.4)
    } setup: { store, cast in
        try PromoTrail.seed(store, trip: cast.trip, stage: .finished)
    }

    static let ep3Settle = PromoScene(id: "ep3-settle", stage: .finished, beat: 6, screen: .trip(.overview)) { director in
        guard let ledger = director.require(director.top as? LedgerViewController, "the finished trip is not on top"),
              let card = await PromoLedger.hero(ledger, director) else { return }
        director.tap(at: CGPoint(x: card.maxX - 82, y: card.minY + 234), "settle") { ledger.showSettlement() }
        guard let sheet = director.require(await director.presented(UIHostingController<AnyView>.self), "the Balances sheet did not open"),
              let transfer = director.require(ledger.settlement.transfers.first, "the trip has no transfer to settle") else { return }
        director.mark("transfers-shown")
        await director.wait(1.4)
        let button = CGPoint(x: sheet.view.convert(sheet.view.bounds, to: nil).midX,
                             y: sheet.view.convert(sheet.view.bounds, to: nil).maxY - sheet.view.safeAreaInsets.bottom - Spacing.s - 26)
        director.tap(at: button, "record") { ledger.confirmSettle(transfer) }
        let alert = { sheet.presentedViewController as? UIAlertController }
        guard await director.until(seconds: 2, { alert().map { !$0.isBeingPresented } ?? false }), let alert = alert() else {
            return director.fail("the repayment alert did not open")
        }
        await director.wait(1.0)
        guard let record = director.require(alert.view.firstLabel(String(localized: "Record")), "no Record button in the repayment alert") else { return }
        director.tap(record, "confirm") {
            alert.dismiss(animated: true)
            do {
                _ = try director.store.recordTransfer(ledgerId: ledger.ledger.id, from: transfer.from, to: transfer.to,
                                                  amount: Money(minor: transfer.minor, currency: ledger.settlement.currency))
            } catch {
                director.fail("the repayment was not recorded: \(error)")
            }
        }
        guard await director.until(seconds: 2, { ledger.settlement.transfers.isEmpty }) else { return director.fail("the trip is still unsettled") }
        await director.wait(0.3)
        director.mark("settled")
        director.mark("receipt")
        await director.wait(1.6)
    } setup: { store, cast in
        try PromoTrail.seed(store, trip: cast.trip, stage: .finished)
    }

    static let ep4Sync = PromoScene(id: "ep4-sync", stage: .finished, beat: 6, screen: .daily) { director in
        guard let ledger = director.require(director.top as? LedgerViewController, "the Home ledger is not on top"),
              await PromoLedger.hero(ledger, director) != nil else { return }
        await director.wait(1)
        let cast = director.cast
        do {
            _ = try director.store.createExpense(ExpenseDraft(
                ledgerId: cast.home.id, merchant: PromoSeed.syncedBill.merchant, category: "groceries", occurredAt: Date(), currency: PromoContent.current.homeCurrency,
                lines: [LineDraft(name: PromoSeed.syncedBill.merchant, amountMinor: PromoSeed.syncedBill.amount,
                                  consumers: [ConsumerDraft(cast.homeMe.id), ConsumerDraft(cast.homeSam.id)])],
                payments: [PaymentDraft(cast.homeSam.id, amountMinor: PromoSeed.syncedBill.amount)]
            ))
        } catch {
            return director.fail("Sam's expense was not written: \(error)")
        }
        guard await director.until(seconds: 1, { ledger.total.minor == 128_400 }) else { return director.fail("the month total is not $1,284.00") }
        director.mark("synced")
        director.mark("receipt")
        await director.wait(3)
    } setup: { store, cast in
        let synced = try store.writer.read { db in
            try String.fetchOne(db, sql: "SELECT id FROM expense WHERE ledgerId = ? AND merchant = ? AND deletedAt IS NULL",
                                arguments: [cast.home.id.description, PromoSeed.syncedBill.merchant])
        }
        guard let id = synced.flatMap(EntityID.init) else { throw PromoSeed.Failure.cast }
        try store.deleteExpense(id: id)
    }

    static let ep4Month = PromoScene(id: "ep4-month", stage: .finished, beat: 6, screen: .daily) { director in
        guard let ledger = director.require(director.top as? LedgerViewController, "the Home ledger is not on top"),
              let card = await PromoLedger.hero(ledger, director) else { return }
        guard ledger.total.minor == 128_400 else { return director.fail("the month total is not $1,284.00") }
        director.mark("month-shown")
        director.mark("receipt")
        await director.wait(1)
        director.tap(at: CGPoint(x: card.minX + 84, y: card.minY + 75), "stats") { ledger.openStats() }
        guard let stats = await PromoLedger.pushed(LedgerStatsViewController.self, director) else { return }
        await director.wait(0.5)
        await PromoLedger.scroll(stats.view, by: 300, over: 1.2, director)
        director.mark("categories")
        await director.wait(1.1)
        director.tap(at: PromoNearby.backButton(director), "back") { director.navigation.popViewController(animated: true) }
        await director.wait(0.7)
        director.tap(at: CGPoint(x: card.midX, y: card.minY + 300), "balance") { ledger.showSettlement() }
        guard director.require(await director.presented(UIHostingController<AnyView>.self), "the Balances sheet did not open") != nil else { return }
        director.mark("balances")
        await director.wait(1.4)
    }

    static let ep4Lock = PromoScene(id: "ep4-lock", stage: .finished, beat: 3, screen: .home) { director in
        guard let home = director.require(director.navigation.viewControllers.first as? HomeViewController, "Home is not the root"),
              let row = await PromoLedger.homeRow(home, director) else { return }
        LedgerAccess.debugAuthenticate = {
            try await Task.sleep(for: .seconds(1))
            return true
        }
        director.tap(at: row, "open") { home.openLedger(director.cast.home) }
        director.mark("faceid")
        guard await director.until(seconds: 3, { (director.top as? LedgerViewController)?.ledger.id == director.cast.home.id }) else {
            return director.fail("the Home ledger did not open after Face ID")
        }
        director.mark("unlocked")
        director.mark("receipt")
        await director.wait(1.2)
    } setup: { _, cast in
        MainActor.assumeIsolated { LedgerAccess.shared.debugProtect(cast.home.id) }
    }
}

@MainActor
enum PromoLedger {
    static func hero(_ ledger: LedgerViewController, _ director: PromoDirector) async -> CGRect? {
        let cell = {
            ledger.dataSource.indexPath(for: .balance).flatMap { ledger.collectionView.cellForItem(at: $0) }.flatMap { $0.isOnScreen ? $0 : nil }
        }
        guard await director.until(seconds: 3, { cell() != nil }), let cell = cell() else {
            director.fail("no summary card on \(ledger.ledger.name)")
            return nil
        }
        return cell.convert(cell.bounds, to: nil)
    }

    static func pushed<Controller: UIViewController>(_ type: Controller.Type, _ director: PromoDirector) async -> Controller? {
        let found = { (director.top as? Controller).flatMap { director.navigation.transitionCoordinator == nil ? $0 : nil } }
        guard await director.until(seconds: 2, { found() != nil }), let controller = found() else {
            director.fail("\(Controller.self) was not pushed")
            return nil
        }
        return controller
    }

    static func homeRow(_ home: HomeViewController, _ director: PromoDirector) async -> CGPoint? {
        guard await director.until(seconds: 3, { home.collectionView.visibleCells.count > 1 }) else {
            director.fail("Home shows no ledgers")
            return nil
        }
        let rows = home.collectionView.visibleCells.filter { $0.bounds.height < 120 }
        guard rows.count == 1, let row = rows.first else {
            director.fail("Home should list exactly one ledger row, found \(rows.count)")
            return nil
        }
        return director.center(of: row)
    }

    static func scroll(_ root: UIView, by distance: CGFloat, over duration: TimeInterval, _ director: PromoDirector) async {
        guard let scrollView = director.require(root.firstSubview(of: UIScrollView.self), "no scroll view to scroll") else { return }
        let start = scrollView.contentOffset
        await PromoFrames.run(for: duration) { progress in
            let eased = progress < 0.5 ? 2 * progress * progress : 1 - pow(-2 * progress + 2, 2) / 2
            scrollView.contentOffset = CGPoint(x: start.x, y: start.y + distance * eased)
        }
    }
}

extension UIView {
    func firstLabel(_ text: String) -> UILabel? {
        for subview in subviews {
            if let label = subview as? UILabel, label.text == text, label.window != nil { return label }
            if let match = subview.firstLabel(text) { return match }
        }
        return nil
    }
}
#endif
