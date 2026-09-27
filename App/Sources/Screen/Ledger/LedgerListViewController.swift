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
        navigationItem.largeTitleDisplayMode = .always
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

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.navigationBar.prefersLargeTitles = true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let actorId = AppServices.actorId
        observation = ValueObservation.tracking { db in
            try Ledger.filter(Column("deletedAt") == nil).order(Column("createdAt").desc).fetchAll(db).map { ledger -> LedgerHomeRow in
                let stats = try LedgerStore.fetchStats(db, ledgerId: ledger.id)
                let settlement = try LedgerStore.fetchSettlement(db, ledgerId: ledger.id)
                let me = try Member.filter(Column("ledgerId") == ledger.id.uuidString && Column("actorId") == actorId.uuidString).fetchOne(db)?.participantId
                let net = settlement.rows.first { $0.participantId == me }?.net
                let incomplete = !stats.missingRates.isEmpty || !settlement.missingRates.isEmpty
                let status: String
                let tone: LedgerHomeRow.Tone
                if incomplete { status = "缺少汇率"; tone = .warning }
                else if let net, net.minor != 0 {
                    status = "\(net.minor > 0 ? "你应收" : "你应付") \(Money(minor: abs(net.minor), currency: net.currency).formatted)"
                    tone = net.minor > 0 ? .receive : .owe
                } else { status = stats.categories.isEmpty ? "还没有消费" : "已两清"; tone = .neutral }
                let activity = try Row.fetchOne(db, sql: """
                        SELECT COUNT(*) AS count, MIN(occurredAt) AS first, MAX(COALESCE(endsAt, occurredAt)) AS last, MAX(createdAt) AS touched
                        FROM expense WHERE ledgerId = ? AND deletedAt IS NULL
                        """, arguments: [ledger.id.uuidString])
                return LedgerHomeRow(
                    ledger: ledger,
                    members: try Participant.filter(Column("ledgerId") == ledger.id.uuidString && Column("deletedAt") == nil).fetchCount(db),
                    total: Money(minor: stats.categories.reduce(0) { $0 + $1.total.minor }, currency: stats.currency),
                    status: status, tone: tone,
                    expenseCount: activity?["count"] ?? 0,
                    firstAt: activity?["first"], lastAt: activity?["last"],
                    touchedAt: activity?["touched"] ?? ledger.createdAt
                )
            }.sorted { $0.touchedAt > $1.touchedAt }
        }.start(
            in: AppServices.store.writer,
            scheduling: .immediate,
            onError: { [weak self] error in self?.showError(error) },
            onChange: { [weak self] ledgers in self?.render(ledgers) }
        )
    }

    private func createLedger() {
        let knowsMe = (try? AppServices.store.profile()) != nil
        let form = CreateLedgerView(knowsMe: knowsMe) { [weak self] input in
            let (ledger, _) = try AppServices.store.createLedger(
                name: input.name, currency: input.currency, settlementCurrency: input.settlementCurrency, note: input.note,
                startsOn: input.startsOn, endsOn: input.endsOn, members: input.members, myName: input.myName)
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
                let chat = try ChatViewController(scope: .home, defaultTargetId: ledger?.id)
                try chat.startMessage(text.trimmingCharacters(in: .whitespacesAndNewlines))
                navigationController?.pushViewController(chat, animated: true)
                return true
            } catch {
                showError(error, offerSettings: !AgentSettings.load().isConfigured)
                return false
            }
        }, onScan: { [weak self] ledger, source in
            UserDefaults.standard.set(ledger.id.uuidString, forKey: "lastOpenedLedger")
            self?.navigationController?.pushViewController(ActivityViewController(ledger: ledger, receiptSource: source), animated: true)
        }, onArchive: { [weak self] row in self?.confirmArchive(row) },
        onUnarchive: { [weak self] row in self?.perform { try AppServices.store.unarchiveLedger(id: row.id) } },
        onDelete: { [weak self] row in self?.confirmDelete(row) },
        onSettings: { [weak self] ledger in
            self?.navigationController?.pushViewController(LedgerSettingsViewController(ledgerId: ledger.id), animated: true)
        })
    }

    private func confirmArchive(_ row: LedgerHomeRow) {
        let archive = { [weak self] in
            guard let self, perform({ try AppServices.store.archiveLedger(id: row.id) }) else { return }
            UndoToast.show(in: navigationController?.view ?? view, message: "「\(row.ledger.name)」已完成") {
                try AppServices.store.unarchiveLedger(id: row.id)
            }
        }
        guard row.tone != .neutral else { return archive() }
        let alert = UIAlertController(title: "还有没结清的余额", message: "「\(row.ledger.name)」\(row.status)。仍要标记为已完成吗？", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "仍然完成", style: .default) { _ in archive() })
        present(alert, animated: true)
    }

    private func confirmDelete(_ row: LedgerHomeRow) {
        let sheet = UIAlertController(title: "删除「\(row.ledger.name)」？", message: "账本和其中的 \(row.expenseCount) 笔账目都会移除，可以撤销。", preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "删除账本", style: .destructive) { [weak self] _ in
            guard let self, perform({ try AppServices.store.deleteLedger(id: row.id) }) else { return }
            UndoToast.show(in: navigationController?.view ?? view, message: "已删除「\(row.ledger.name)」") {
                try AppServices.store.restoreLedger(id: row.id)
            }
        })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(sheet, animated: true)
    }

    @discardableResult
    private func perform(_ change: () throws -> Void) -> Bool {
        do {
            try change()
            return true
        } catch {
            showError(error)
            return false
        }
    }
}
