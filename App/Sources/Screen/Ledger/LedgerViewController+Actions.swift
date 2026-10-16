import CoreLocation
import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

extension LedgerViewController {
    func exportLedger(to destination: LedgerExportController.Destination) {
        guard AISource.current != .local else { return startExport(to: destination) }
        guard AccountModel.shared.isSignedIn else {
            let alert = UIAlertController(title: String(localized: "Export is a Nyatabi Pro feature"), message: String(localized: "Sign in to Nyatabi and subscribe to Pro to export Excel spreadsheets."), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
            alert.addAction(UIAlertAction(title: String(localized: "Sign In"), style: .default) { [weak self] _ in
                self?.navigationController?.pushViewController(AgentSettingsViewController(), animated: true)
            })
            return present(alert, animated: true)
        }
        Task {
            await BillingModel.shared.refresh()
            if BillingModel.shared.isPro { startExport(to: destination) } else { present(PaywallViewController(context: .export, onFinish: { [weak self] in self?.startExport(to: destination) }), animated: true) }
        }
    }

    func startExport(to destination: LedgerExportController.Destination) {
        guard exportController == nil else { return }
        let controller = LedgerExportController()
        exportController = controller
        controller.start(from: self, ledger: ledger, destination: destination) { [weak self] in self?.exportController = nil }
    }

    func openMap(placeId: EntityID? = nil, expenseId: EntityID? = nil) {
        if ledger.isTrip { openJourneyMap(placeId: placeId, expenseId: expenseId); return }
        navigationController?.pushViewController(LedgerMapViewController(ledgerId: ledger.id, initialPlaceId: placeId), animated: true)
    }

    var settlementView: AnyView {
        AnyView(NavigationStack {
            List {
                BalanceCardView(settlement: settlement, myParticipantId: myParticipantId, participants: participants) { [weak self] transfer in
                    self?.confirmSettle(transfer)
                }
                .disabled(isReadOnly)
                .listRowBackground(Color.cardBackground)
            }
            .scrollContentBackground(.hidden)
            .background(Color.pageBackground)
            .contentMargins(.top, Spacing.s, for: .scrollContent)
            .scrollEdgeEffectStyle(.hard, for: .bottom)
            .safeAreaBar(edge: .bottom, spacing: Spacing.l) {
                if !isReadOnly {
                    SettleActionButton(settlement: settlement, myParticipantId: myParticipantId) { [weak self] transfer in
                        self?.confirmSettle(transfer)
                    }
                }
            }
            .navigationTitle("Balances")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button("Done", systemImage: "checkmark") { [weak self] in self?.dismiss(animated: true) }
            } }
        })
    }

    func showSettlement() {
        let host = UIHostingController(rootView: settlementView)
        host.sheetPresentationController?.detents = [.medium(), .large()]
        settlementHost = host
        present(host, animated: true)
    }

    func updateRecentChatsDraft() {
        recentChats.composerEmpty = bottomBar.text.isEmpty && bottomBar.attachments.isEmpty
    }

    @discardableResult
    func openChat() -> ChatViewController? {
        guard let chat = try? ChatViewController(ledger: ledger) else { return nil }
        bottomBar.focusInput(false)
        navigationController?.pushViewController(chat, animated: true)
        return chat
    }

    func openReceipt(_ id: EntityID, recognize: Bool = false) {
        #if DEBUG
        if recognize { PromoMedia.startReading(id) }
        #endif
        navigationController?.pushViewController(ReceiptResultViewController(ledger: ledger, receiptId: id, recognize: recognize, readOnly: isReadOnly), animated: true)
    }

    func askSignIn(_ text: String) {
        bottomBar.focusInput(false)
        presentSignIn(.compose(text), onSignedIn: { [weak self] in
            self?.bottomBar.onSend?(text)
        }, onManual: { [weak self] in self?.writeExpense() })
    }

    func confirmSettle(_ transfer: PlannedTransfer) {
        guard !isReadOnly else { return }
        let amount = Money(minor: transfer.minor, currency: settlement.currency)
        let alert = UIAlertController(
            title: String(localized: "Record Repayment"),
            message: String(localized: "Did \(settlement.name(transfer.from)) pay \(settlement.name(transfer.to)) \(amount.formatted)?"),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Record"), style: .default) { [weak self] _ in
            guard let self else { return }
            do {
                try AppServices.store.recordTransfer(ledgerId: ledger.id, from: transfer.from, to: transfer.to, amount: amount)
            } catch {
                let failure = UIAlertController(title: String(localized: "Couldn't record"), message: NetworkFailure.message(error), preferredStyle: .alert)
                failure.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                (presentedViewController ?? self).present(failure, animated: true)
            }
        })
        (presentedViewController ?? self).present(alert, animated: true)
    }

    // The strip lives in a self-sizing hosted header, which keeps its old height unless the item is reconfigured.
    func watchFootprintStrip() {
        let ledgerId = ledger.id
        footprintWatch = Task { [weak self] in
            var last: (Bool, CLAuthorizationStatus, Bool, Int, Bool)?
            for await state in Observations({ (BillingModel.shared.isPro, FootprintRecorder.shared.authorization, FootprintRecorder.shared.isRecordingManually(ledgerId: ledgerId),
                                               CompanionLocations.shared.companions(in: ledgerId).count { $0.fix != nil }, CompanionLocations.shared.isSharing(ledgerId)) }) {
                guard let self else { return }
                if let last, last == state { continue }
                if last != nil { reloadBalance() }
                last = state
            }
        }
    }

    func loadTrail() {
        trail = ledger.isTrip && TripStage(ledger: ledger, now: .now) == .finished ? TrailTripLoader.load(ledger) : nil
        configureNavigationMenu()
    }

    func openTrail(_ action: TrailAction, days: Set<String>? = nil, from presenter: UIViewController? = nil) {
        guard let trail else { return }
        switch action {
        case .replay:
            let ledger = ledger
            weak var host: UIViewController?
            let replay = UIHostingController(rootView: TrailProLive {
                TrailReplayView(trip: trail, summary: { RecapVideo.summary(ledger) }) { [weak self] in self?.openTrail(.export, from: host) }
            })
            host = replay
            replay.modalPresentationStyle = .fullScreen
            present(replay, animated: true)
        case .days:
            let recap = UIHostingController(rootView: TrailProLive {
                TrailDayRecapView(trip: trail) { [weak self] date in self?.openTrail(.export, days: date.map { [$0] }) }
            })
            recap.title = String(localized: "By Day")
            recap.navigationItem.largeTitleDisplayMode = .never
            navigationController?.pushViewController(recap, animated: true)
        case .share:
            FootprintShareViewController.present(.trip(trail), from: presenter ?? navigationController?.topViewController ?? self)
        case .export:
            let host = presenter ?? navigationController?.topViewController ?? self
            let exportSheet = { host.present(UIHostingController(rootView: TrailExportSheet(trip: trail, days: days)), animated: true) }
            guard BillingModel.shared.isPro else {
                return host.present(PaywallViewController(context: .trackExport, onFinish: exportSheet), animated: true)
            }
            exportSheet()
        }
    }

    func reloadBalance() {
        settlementHost?.rootView = settlementView
        updateNavigationTitle()
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(.balance) != nil else { return }
        snapshot.reconfigureItems([.balance, .filterResult].filter { snapshot.indexOfItem($0) != nil })
        dataSource.apply(snapshot, animatingDifferences: false) { [weak self] in self?.positionFilterBar() }
    }
}
