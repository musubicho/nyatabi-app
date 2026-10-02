import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

struct ExpenseDetailView: View {
    var detail: ExpenseDetail?
    var myParticipantId: EntityID?
    var onOpenMap: (EntityID) -> Void = { _ in }

    var body: some View {
        if let detail {
            content(detail)
        } else {
            ContentUnavailableView("这笔消费已删除", systemImage: "trash")
        }
    }

    private func content(_ detail: ExpenseDetail) -> some View {
        List {
            Group {
            Section {
                header(detail)
                    .listRowBackground(Color.clear)
                    .padding(.horizontal, Spacing.s)
                    .listRowInsets(EdgeInsets())
            }
            ExpenseOverwrittenSection(expenseId: detail.expense.id, version: detail.expense.version)
                .disabled(detail.isReadOnly)
            if detail.participantCount > 1 {
                Section("分账") {
                    ForEach(detail.payments, id: \.self) { payment in
                        PersonRow(name: "\(payment.participantName) 付款", initial: payment.participantName, avatar: payment.participantAvatar, subtitle: payment.method.map(Self.methodName), amount: detail.money(payment.amountMinor))
                    }
                    ForEach(detail.shares, id: \.self) { share in
                        PersonRow(
                            name: share.participantId == myParticipantId ? "\(share.participantName)（你）" : share.participantName,
                            initial: share.participantName,
                            avatar: share.participantAvatar,
                            subtitle: "应承担 · " + shareSubtitle(share, detail),
                            amount: detail.money(share.owedMinor)
                        )
                    }
                }
            } else if let method = detail.payments.first?.method {
                Section {
                    LabeledContent("支付方式", value: Self.methodName(method))
                }
            }
            if detail.lines.count > 1 || detail.lines.first?.name != detail.expense.merchant {
                Section("明细 · \(detail.lines.count) 项") {
                    ForEach(detail.lines) { line in
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            HStack(spacing: Spacing.s) {
                                Text(line.name)
                                Spacer(minLength: Spacing.xs)
                                if line.quantity > 1 { Text("× \(line.quantity)").font(.footnote).foregroundStyle(.secondary) }
                                Text(detail.money(line.amountMinor).formatted).monospacedDigit()
                            }
                            if detail.participantCount > 1 {
                                ForEach(detail.lineShares.filter { $0.lineId == line.id }, id: \.participantId) { share in
                                    HStack {
                                        Text(share.participantName)
                                        Spacer()
                                        Text(detail.money(share.owedMinor).formatted).monospacedDigit()
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .font(.subheadline)
                    }
                }
            }
            ExpenseReceiptSection(expenseId: detail.expense.id).id(detail.expense.id)
            ExpensePlaceSection(
                expenseId: detail.expense.id,
                ledgerId: detail.expense.ledgerId,
                occurredAt: detail.expense.occurredAt,
                place: detail.place,
                placeQuery: detail.placeQuery,
                isReadOnly: detail.isReadOnly,
                onOpenMap: onOpenMap
            )
            if let note = detail.expense.note, !note.isEmpty {
                Section {
                    Label {
                        Text(note).textSelection(.enabled)
                    } icon: {
                        Image(systemName: "text.alignleft").foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                }
            }
            Section {
            } footer: {
                Text("\(detail.expense.source == .agent ? "由饭团记录" : "手动记录") · \(ExpenseDates.day(detail.expense.createdAt)) \(ExpenseDates.time(detail.expense.createdAt))")
            }
            }
            .listRowBackground(Color.cardBackground)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
        .listSectionSpacing(Spacing.l)
        .contentMargins(.top, Spacing.s, for: .scrollContent)
    }

    private func header(_ detail: ExpenseDetail) -> some View {
        let category = detail.expense.category
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.s) {
                Image(decorative: CategoryStyle.illustration(for: category))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 28, height: 28)
                Text(category?.isEmpty == false ? category! : "未分类")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Text(detail.expense.merchant)
                .font(.title2.weight(.semibold))
                .padding(.top, Spacing.xs)
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Text(detail.total.formatted)
                    .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let settled = detail.settled(detail.total.minor) {
                    Text("≈ \(settled.formatted)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            if let original = detail.expense.original {
                Text("标价 \(original.formatted)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Text(occurredLabel(detail.expense))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func shareSubtitle(_ share: ExpenseDetail.Share, _ detail: ExpenseDetail) -> String {
        let total = detail.total.minor
        let percent = total > 0 ? "\(Int((Double(share.owedMinor) / Double(total) * 100).rounded()))%" : nil
        let settled = detail.settled(share.owedMinor).map { "≈ \($0.formatted)" }
        return [percent, settled].compactMap { $0 }.joined(separator: " · ")
    }

    private func occurredLabel(_ expense: Expense) -> String {
        let zone = TimeZone(identifier: expense.timeZone) ?? .current
        let label = ExpenseDates.label(expense.occurredAt, expense.endsAt, timeZone: zone)
        guard let name = ExpenseDates.zoneName(zone, at: expense.occurredAt) else { return label }
        return "\(label) · \(name)"
    }

    private static func methodName(_ method: String) -> String {
        switch method {
        case "cash": "现金"
        case "card": "信用卡"
        case "alipay": "支付宝"
        case "wechat": "微信支付"
        default: method
        }
    }
}

private struct PersonRow: View {
    var name: String
    var initial: String
    var avatar: String?
    var subtitle: String?
    var amount: Money

    var body: some View {
        HStack(spacing: Spacing.m) {
            AvatarView(name: initial, avatar: avatar)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Spacer(minLength: Spacing.s)
            Text(amount.formatted).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

final class ExpenseDetailViewController: UIHostingController<ExpenseDetailView> {
    private var observation: AnyDatabaseCancellable?

    private let expenseId: EntityID

    init(expenseId: EntityID, myParticipantId: EntityID?) {
        self.expenseId = expenseId
        super.init(rootView: ExpenseDetailView(detail: nil, myParticipantId: myParticipantId))
        navigationItem.largeTitleDisplayMode = .never
        title = "消费详情"
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [
            UIAction(title: "编辑", image: UIImage(systemName: "pencil")) { [weak self] _ in self?.edit() },
            UIAction(title: "删除", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.confirmDelete() },
        ]))
        rootView.onOpenMap = { [weak self] placeId in self?.openMap(placeId: placeId) }
        let store = AppServices.store
        observation = store.observeExpenseDetail(expenseId: expenseId).start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] detail in
            self?.rootView.detail = detail
            self?.navigationItem.rightBarButtonItem?.isEnabled = detail.map { !$0.isReadOnly } ?? false
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private var isSheetRoot: Bool { presentingViewController != nil && navigationController?.viewControllers.first === self }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard isSheetRoot else { return }
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
    }

    private var ledger: Ledger? {
        guard let ledgerId = rootView.detail?.expense.ledgerId else { return nil }
        return try? AppServices.store.writer.read { try Ledger.fetchOne($0, key: ledgerId.description) }
    }

    private func edit() {
        guard let ledger else { return }
        let id = expenseId
        ExpenseForm.present(from: self, ledger: ledger, expenseId: id) { [weak self] previous in
            guard let self, let previous else { return }
            Toast.show("已修改") {
                let current = try AppServices.store.editableExpense(id: id)
                try AppServices.store.updateExpense(id: id, previous.draft, expectedVersion: current.version)
            }
        }
    }

    private func confirmDelete() {
        guard let merchant = rootView.detail?.expense.merchant else { return }
        let alert = UIAlertController(title: "删除「\(merchant)」？", message: "余额会随之更新。", preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in
            guard let self else { return }
            let id = expenseId
            do {
                try AppServices.store.deleteExpense(id: id)
            } catch {
                let failure = UIAlertController(title: "没能删除", message: error.localizedDescription, preferredStyle: .alert)
                failure.addAction(UIAlertAction(title: "好", style: .default))
                present(failure, animated: true)
                return
            }
            if isSheetRoot { dismiss(animated: true) } else { navigationController?.popViewController(animated: true) }
            Toast.show("已删除「\(merchant)」") {
                try AppServices.store.restoreExpense(id: id)
            }
        })
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(alert, animated: true)
    }

    private func openMap(placeId: EntityID) {
        guard let ledgerId = rootView.detail?.expense.ledgerId else { return }
        navigationController?.pushViewController(LedgerMapViewController(ledgerId: ledgerId, initialPlaceId: placeId), animated: true)
    }
}
