import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

final class LedgerListViewController: UIHostingController<LedgerListView> {
    private var observation: AnyDatabaseCancellable?

    init() {
        super.init(rootView: LedgerListView())
        title = "账本"
        navigationItem.largeTitleDisplayMode = .never
        let settings = UIBarButtonItem(image: UIImage(systemName: "gearshape"), primaryAction: UIAction { [weak self] _ in
            self?.navigationController?.pushViewController(AgentSettingsViewController(), animated: true)
        })
        settings.accessibilityLabel = "AI 设置"
        let create = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { [weak self] _ in self?.createLedger() })
        create.accessibilityLabel = "新建账本"
        navigationItem.rightBarButtonItems = [create, settings]
        #if DEBUG
        let debug = UIBarButtonItem(image: UIImage(systemName: "ladybug"), primaryAction: UIAction { [weak self] _ in
            self?.navigationController?.pushViewController(DebugViewController(), animated: true)
        })
        debug.accessibilityIdentifier = "debug-open"
        debug.accessibilityLabel = "Debug"
        navigationItem.leftBarButtonItem = debug
        #endif
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        let actorId = AppServices.actorId
        observation = ValueObservation.tracking { db in
            try Ledger.filter(Column("deletedAt") == nil).order(Column("createdAt").desc).fetchAll(db).map { ledger in
                let stats = try LedgerStore.fetchStats(db, ledgerId: ledger.id)
                let settlement = try LedgerStore.fetchSettlement(db, ledgerId: ledger.id)
                let me = try Member.filter(Column("ledgerId") == ledger.id.uuidString && Column("actorId") == actorId.uuidString).fetchOne(db)?.participantId
                let net = settlement.rows.first { $0.participantId == me }?.net
                let incomplete = !stats.missingRates.isEmpty || !settlement.missingRates.isEmpty
                let status: String
                if incomplete { status = "缺少汇率，部分金额未计入" }
                else if let net, net.minor != 0 { status = "\(net.minor > 0 ? "你应收" : "你应付") \(Money(minor: abs(net.minor), currency: net.currency).formatted)" }
                else { status = stats.categories.isEmpty ? "记下第一笔消费" : "你已两清" }
                return LedgerHomeRow(ledger: ledger, members: try Participant.filter(Column("ledgerId") == ledger.id.uuidString && Column("deletedAt") == nil).fetchCount(db), total: Money(minor: stats.categories.reduce(0) { $0 + $1.total.minor }, currency: stats.currency), status: status, incomplete: incomplete)
            }
        }.start(
            in: AppServices.store.writer,
            scheduling: .immediate,
            onError: { [weak self] error in self?.showError(error) },
            onChange: { [weak self] ledgers in self?.render(ledgers) }
        )
    }

    private func createLedger() {
        let form = CreateLedgerView { [weak self] name, currency, myName in
            let (ledger, _) = try AppServices.store.createLedger(name: name, currency: currency, myName: myName)
            self?.dismiss(animated: true) { [weak self] in
                self?.openLedger(ledger)
            }
        }
        present(UIHostingController(rootView: form), animated: true)
    }

    private func openLedger(_ ledger: Ledger) {
        UserDefaults.standard.set(ledger.id.uuidString, forKey: "lastOpenedLedger")
        navigationController?.pushViewController(ActivityViewController(ledger: ledger), animated: true)
    }

    private func showError(_ error: Error, offerSettings: Bool = false) {
        let alert = UIAlertController(title: "暂时无法完成", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        if offerSettings {
            alert.addAction(UIAlertAction(title: "去设置", style: .default) { [weak self] _ in
                self?.navigationController?.pushViewController(AgentSettingsViewController(), animated: true)
            })
        }
        present(alert, animated: true)
    }

    private func render(_ rows: [LedgerHomeRow]) {
        rootView = LedgerListView(rows: rows, onCreate: { [weak self] in self?.createLedger() }, onSelect: { [weak self] ledger in
            self?.openLedger(ledger)
        }, onSend: { [weak self] ledger, text in
            guard let self else { return false }
            do {
                let chat = try ChatViewController(ledger: ledger)
                try chat.startMessage(text.trimmingCharacters(in: .whitespacesAndNewlines))
                UserDefaults.standard.set(ledger.id.uuidString, forKey: "lastOpenedLedger")
                navigationController?.pushViewController(chat, animated: true)
                return true
            } catch {
                showError(error, offerSettings: !AgentSettings.load().isConfigured)
                return false
            }
        }, onScan: { [weak self] ledger, source in
            UserDefaults.standard.set(ledger.id.uuidString, forKey: "lastOpenedLedger")
            self?.navigationController?.pushViewController(ActivityViewController(ledger: ledger, receiptSource: source), animated: true)
        })
    }
}
