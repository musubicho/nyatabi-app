import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

struct ExpenseFormView: View {
    static let categories = CategoryPresets.all.map(\.name)

    let participants: [Participant]
    let currencies: [String]
    let base: ExpenseDraft
    var onCancel: () -> Void
    var onSave: (ExpenseDraft) async throws -> Void

    @State private var itemLines: [LineDraft]
    @State private var merchant: String
    @State private var amount: String
    @State private var currency: String
    @State private var payer: EntityID
    @State private var consumers: Set<EntityID>
    @State private var exactMode: Bool
    @State private var exactAmounts: [EntityID: String]
    @State private var occurredAt: Date
    @State private var spansDays: Bool
    @State private var endsAt: Date
    @State private var category: String
    @State private var note: String
    @State private var hasOriginal: Bool
    @State private var originalAmount: String
    @State private var originalCurrency: String
    @State private var error: String?
    @State private var saving = false

    init(participants: [Participant], currencies: [String], base: ExpenseDraft, onCancel: @escaping () -> Void, onSave: @escaping (ExpenseDraft) async throws -> Void) {
        self.participants = participants
        self.currencies = currencies
        self.base = base
        self.onCancel = onCancel
        self.onSave = onSave
        _itemLines = State(initialValue: base.lines)
        _merchant = State(initialValue: base.merchant)
        _amount = State(initialValue: base.totalMinor > 0 ? Money(minor: base.totalMinor, currency: base.currency).plainText : "")
        _currency = State(initialValue: base.currency)
        _payer = State(initialValue: base.payments.first?.participantId ?? participants.first!.id)
        _consumers = State(initialValue: Set(base.lines.first?.consumers.map(\.participantId) ?? participants.map(\.id)))
        let exactLine = base.lines.count == 1 && base.lines[0].splitRule == .exact ? base.lines[0] : nil
        _exactMode = State(initialValue: exactLine != nil)
        _exactAmounts = State(initialValue: Dictionary(uniqueKeysWithValues: (exactLine?.consumers ?? []).compactMap { consumer in
            consumer.exactMinor.map { (consumer.participantId, Money(minor: $0, currency: base.currency).plainText) }
        }))
        _occurredAt = State(initialValue: base.occurredAt)
        _spansDays = State(initialValue: base.endsAt != nil)
        _endsAt = State(initialValue: base.endsAt ?? base.occurredAt.addingTimeInterval(86400))
        _category = State(initialValue: base.category ?? "")
        _note = State(initialValue: base.note ?? "")
        _hasOriginal = State(initialValue: base.original != nil)
        _originalAmount = State(initialValue: base.original?.plainText ?? "")
        _originalCurrency = State(initialValue: base.original?.currency ?? currencies.first { $0 != base.currency } ?? "JPY")
    }

    private var isItemized: Bool { base.lines.count > 1 || base.lines.first.map { $0.name != base.merchant || $0.quantity > 1 } == true }
    private var timeZone: TimeZone { TimeZone(identifier: base.timeZone) ?? .current }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("商户或事项", text: $merchant)
                    HStack {
                        TextField("金额", text: $amount)
                            .keyboardType(.decimalPad)
                            .monospacedDigit()
                            .disabled(isItemized)
                        Picker("币种", selection: $currency) {
                            ForEach(currencies, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                        .disabled(isItemized)
                    }
                    Picker("分类", selection: $category) {
                        Text("未分类").tag("")
                        ForEach(Self.categories + (Self.categories.contains(category) || category.isEmpty ? [] : [category]), id: \.self) { Text($0).tag($0) }
                    }
                }
                Section("垫付人") {
                    Picker("垫付人", selection: $payer) {
                        ForEach(participants) { Text($0.name).tag($0.id) }
                    }
                    .pickerStyle(.segmented)
                }
                if isItemized {
                    Section {
                        Button("全部由所有人均摊") {
                            for index in itemLines.indices {
                                setItemConsumers(index, ids: Set(participants.map(\.id)))
                            }
                        }
                        ForEach(itemLines.indices, id: \.self) { index in
                            DisclosureGroup {
                                ForEach(participants) { participant in
                                    Toggle(participant.name, isOn: Binding(
                                        get: { itemLines[index].consumers.contains { $0.participantId == participant.id } },
                                        set: { selected in
                                            var ids = Set(itemLines[index].consumers.map(\.participantId))
                                            if selected { ids.insert(participant.id) } else { ids.remove(participant.id) }
                                            setItemConsumers(index, ids: ids)
                                        }
                                    ))
                                    .accessibilityLabel("\(itemLines[index].name)，\(participant.name)参与分摊")
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(itemLines[index].name)
                                        if itemLines[index].quantity > 1 { Text("× \(itemLines[index].quantity)").foregroundStyle(.secondary) }
                                        Spacer()
                                        Text(Money(minor: itemLines[index].amountMinor, currency: currency).formatted).monospacedDigit()
                                    }
                                    Text(itemSplitLabel(itemLines[index]))
                                        .font(.caption)
                                        .foregroundStyle(itemLines[index].consumers.isEmpty && itemLines[index].splitRule != .proportional ? Color.orange : Color.secondary)
                                }
                            }
                        }
                    } header: {
                        Text("商品分摊 · \(itemLines.count) 项")
                    } footer: {
                        Text("点开商品选择由谁承担，选多人时均摊。付款人只表示谁先垫付；修改参与人会将该项改为均摊。")
                    }
                    Section("每人应承担") {
                        if let totals = itemTotals {
                            ForEach(participants) { participant in
                                LabeledContent(participant.name, value: Money(minor: totals[participant.id, default: 0], currency: currency).formatted)
                                    .monospacedDigit()
                            }
                        } else {
                            Label("还有商品待分配", systemImage: "exclamationmark.circle")
                                .foregroundStyle(.orange)
                        }
                    }
                } else {
                    Section {
                        Picker("分摊方式", selection: $exactMode) {
                            Text("均分").tag(false)
                            Text("指定金额").tag(true)
                        }
                        .pickerStyle(.segmented)
                        ForEach(participants) { participant in
                            if exactMode {
                                HStack {
                                    Text(participant.name)
                                    TextField("0", text: Binding(
                                        get: { exactAmounts[participant.id] ?? "" },
                                        set: { exactAmounts[participant.id] = $0 }
                                    ))
                                    .keyboardType(.decimalPad)
                                    .multilineTextAlignment(.trailing)
                                    .monospacedDigit()
                                }
                            } else {
                                Toggle(participant.name, isOn: Binding(
                                    get: { consumers.contains(participant.id) },
                                    set: { if $0 { consumers.insert(participant.id) } else { consumers.remove(participant.id) } }
                                ))
                            }
                        }
                    } header: {
                        Text(exactMode ? "按金额分摊" : "参与分摊 · \(consumers.count) 人")
                    } footer: {
                        if exactMode, let remaining = exactRemaining {
                            Text(remaining.minor == 0 ? "已分完" : remaining.minor > 0 ? "还差 \(remaining.formatted)" : "超出 \(Money(minor: -remaining.minor, currency: currency).formatted)")
                        }
                    }
                }
                Section {
                    DatePicker(spansDays ? "开始" : "时间", selection: $occurredAt)
                    Toggle("跨天（住宿、租车）", isOn: $spansDays)
                    if spansDays {
                        DatePicker("结束", selection: $endsAt, in: occurredAt...)
                    }
                }
                .environment(\.timeZone, timeZone)
                Section {
                    Toggle("标价币种不同", isOn: $hasOriginal)
                    if hasOriginal {
                        HStack {
                            TextField("标价金额", text: $originalAmount)
                                .keyboardType(.decimalPad)
                                .monospacedDigit()
                            Picker("标价币种", selection: $originalCurrency) {
                                ForEach(Set(currencies + [originalCurrency]).sorted(), id: \.self) { Text($0).tag($0) }
                            }
                            .labelsHidden()
                        }
                    }
                } footer: {
                    Text("如支付宝按人民币扣款、小票标价日元。")
                }
                Section("备注") {
                    TextField("备注", text: $note, axis: .vertical)
                }
            }
            .navigationTitle(base.totalMinor > 0 ? "编辑消费" : "记一笔")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", action: onCancel).disabled(saving) }
                ToolbarItem(placement: .confirmationAction) { Button(saving ? "保存中…" : "保存", action: save).disabled(saving || merchant.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
            .alert("保存失败", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
            .interactiveDismissDisabled(saving)
        }
    }

    private func setItemConsumers(_ index: Int, ids: Set<EntityID>) {
        itemLines[index].splitRule = .weighted
        itemLines[index].consumers = participants.filter { ids.contains($0.id) }.map { ConsumerDraft($0.id) }
    }

    private func itemSplitLabel(_ line: LineDraft) -> String {
        if line.splitRule == .proportional { return "按商品金额比例分摊" }
        let names = participants.filter { person in line.consumers.contains { $0.participantId == person.id } }.map(\.name)
        if names.isEmpty { return "待分配" }
        let rule = line.splitRule == .exact ? "指定金额" : line.consumers.contains { $0.weight != 1 } ? "按份额" : names.count == 1 ? "独享" : "均摊"
        return names.joined(separator: "、") + " · " + rule
    }

    private var itemTotals: [EntityID: Int64]? {
        var draft = base
        draft.lines = itemLines
        guard let aggregate = try? ExpenseBuilder.build(draft, ledgerParticipantIds: Set(participants.map(\.id)), actorId: base.ledgerId) else { return nil }
        return Dictionary(grouping: aggregate.entries.filter { $0.lineId != nil }, by: \.participantId)
            .mapValues { -$0.reduce(0) { $0 + $1.amountMinor } }
    }

    private var exactRemaining: Money? {
        guard let total = Money(parsing: amount, currency: currency) else { return nil }
        let assigned = exactAmounts.values.compactMap { Money(parsing: $0, currency: currency)?.minor }.reduce(0, +)
        return Money(minor: total.minor - assigned, currency: currency)
    }

    private func save() {
        guard !saving else { return }
        saving = true
        Task { @MainActor in
            defer { saving = false }
            do { try await onSave(makeDraft()) }
            catch { self.error = error.localizedDescription }
        }
    }

    private func makeDraft() throws -> ExpenseDraft {
        var draft = base
        draft.merchant = merchant.trimmingCharacters(in: .whitespaces)
        draft.category = category.isEmpty ? nil : category
        draft.note = note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : note
        draft.occurredAt = occurredAt
        draft.endsAt = spansDays ? endsAt : nil
        draft.currency = currency
        if hasOriginal {
            guard let original = Money(parsing: originalAmount, currency: originalCurrency) else { throw FormError("标价金额无效") }
            draft.original = original
        } else {
            draft.original = nil
        }
        let total: Int64
        if isItemized {
            guard itemLines.allSatisfy({ $0.splitRule == .proportional || !$0.consumers.isEmpty }) else {
                throw FormError("请为每件商品选择参与分摊的人")
            }
            draft.lines = itemLines
            total = draft.totalMinor
        } else {
            guard let money = Money(parsing: amount, currency: currency) else { throw FormError("金额无效") }
            total = money.minor
            if exactMode {
                var shares: [ConsumerDraft] = []
                for participant in participants {
                    let text = (exactAmounts[participant.id] ?? "").trimmingCharacters(in: .whitespaces)
                    guard !text.isEmpty, text != "0" else { continue }
                    guard let share = Money(parsing: text, currency: currency) else { throw FormError("\(participant.name) 的金额无效") }
                    shares.append(ConsumerDraft(participant.id, exactMinor: share.minor))
                }
                guard !shares.isEmpty else { throw FormError("至少填写一位参与人的金额") }
                guard exactRemaining?.minor == 0 else { throw FormError("每人金额合计需等于总额") }
                draft.lines = [LineDraft(name: draft.merchant, amountMinor: total, splitRule: .exact, consumers: shares)]
            } else {
                guard !consumers.isEmpty else { throw FormError("至少选择一位参与人") }
                let ordered = participants.map(\.id).filter(consumers.contains)
                draft.lines = [LineDraft(name: draft.merchant, amountMinor: total, consumers: ordered.map { ConsumerDraft($0) })]
            }
        }
        let method = base.payments.first { $0.participantId == payer }?.method
        draft.payments = [PaymentDraft(payer, amountMinor: total, method: method)]
        return draft
    }
}

private struct FormError: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum ExpenseForm {
    @MainActor
    static func present(from presenter: UIViewController, ledger: Ledger, expenseId: EntityID? = nil, onSaved: @escaping (_ previous: EditableExpense?) -> Void = { _ in }) {
        let store = AppServices.store
        do {
            guard try !store.writer.read({ try LedgerStore.isLedgerReadOnly($0, ledgerId: ledger.id) }) else { throw SyncWriteError.ledgerReadOnly }
            let participants = try store.participants(ledgerId: ledger.id)
            guard !participants.isEmpty else { return }
            let editable = try expenseId.map { try store.editableExpense(id: $0) }
            let inUse = try store.writer.read { try LedgerStore.fetchCurrenciesInUse($0, ledgerId: ledger.id) }
            let base = editable?.draft ?? ExpenseDraft(
                ledgerId: ledger.id, merchant: "", occurredAt: .now, currency: ledger.defaultCurrency, lines: [],
                payments: [PaymentDraft(myParticipantId(ledger) ?? participants[0].id, amountMinor: 0)]
            )
            let currencies = Set(CurrencyPresets.common + inUse + [ledger.defaultCurrency, ledger.settlementCurrency, base.currency]).sorted()
            var controller: UIViewController?
            let form = ExpenseFormView(participants: participants, currencies: currencies, base: base) {
                controller?.dismiss(animated: true)
            } onSave: { draft in
                guard try await !store.writer.read({ try LedgerStore.isLedgerReadOnly($0, ledgerId: ledger.id) }) else { throw SyncWriteError.ledgerReadOnly }
                guard let controller, try await ExpenseRateCompletion.ensure(currency: draft.currency, ledgerId: ledger.id, from: controller) else { return }
                if let expenseId, let editable {
                    try store.updateExpense(id: expenseId, draft, expectedVersion: editable.version)
                } else {
                    try store.createExpense(draft)
                }
                controller.dismiss(animated: true)
                onSaved(editable)
            }
            controller = UIHostingController(rootView: form)
            presenter.present(controller!, animated: true)
        } catch {
            let alert = UIAlertController(title: "无法打开", message: error.localizedDescription, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "好", style: .default))
            presenter.present(alert, animated: true)
        }
    }

    @MainActor
    static func myParticipantId(_ ledger: Ledger) -> EntityID? {
        let store = AppServices.store
        return try? store.writer.read { db in
            try Member.filter(GRDB.Column("ledgerId") == ledger.id.description && GRDB.Column("actorId") == store.actorId.description)
                .fetchOne(db)?.participantId
        }
    }
}
