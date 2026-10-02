import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

struct ExpenseFormView: View {
    static let categories = CategoryPresets.all.map(\.name)

    @State private var participants: [Participant]
    @State private var newGuests: [GuestDraft]
    @State private var includedGuests: Set<EntityID>
    @State private var guestEntry: GuestEntry?
    private enum GuestEntry: String, Identifiable { case payer, split, items; var id: String { rawValue } }
    let currencies: [String]
    let base: ExpenseDraft
    var ledgerName = ""
    var settlementCurrency = ""
    var rates: [String: Decimal] = [:]
    var plans: [Plan] = []
    var planTimeZone: TimeZone = .current
    var isEditing = false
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
    @State private var expanded: Bool
    @State private var categoryTouched = false
    @State private var planId: EntityID?
    @FocusState private var amountFocused: Bool

    init(participants: [Participant], currencies: [String], base: ExpenseDraft, ledgerName: String = "", settlementCurrency: String = "",
         rates: [String: Decimal] = [:], plans: [Plan] = [], planTimeZone: TimeZone = .current, isEditing: Bool = false, onCancel: @escaping () -> Void, onSave: @escaping (ExpenseDraft) async throws -> Void) {
        let people = participants + base.newGuests.map { $0.participant(ledgerId: base.ledgerId, actorId: AppServices.store.actorId) }
        let referenced = Set(base.payments.map(\.participantId) + base.lines.flatMap { $0.consumers.map(\.participantId) })
        let visible = people.filter { !$0.isGuest || referenced.contains($0.id) }
        _participants = State(initialValue: people)
        _newGuests = State(initialValue: base.newGuests)
        _includedGuests = State(initialValue: Set(people.filter { $0.isGuest && referenced.contains($0.id) }.map(\.id)))
        self.currencies = currencies
        self.base = base
        self.ledgerName = ledgerName
        self.settlementCurrency = settlementCurrency
        self.rates = rates
        self.plans = plans
        self.planTimeZone = planTimeZone
        self.isEditing = isEditing
        _planId = State(initialValue: base.planId)
        _expanded = State(initialValue: base.totalMinor > 0)
        self.onCancel = onCancel
        self.onSave = onSave
        _itemLines = State(initialValue: base.lines.map { line in
            guard visible.count == 1 else { return line }
            var line = line
            line.splitRule = .weighted
            line.consumers = [ConsumerDraft(visible[0].id)]
            return line
        })
        _merchant = State(initialValue: base.merchant)
        _amount = State(initialValue: base.totalMinor > 0 ? Money(minor: base.totalMinor, currency: base.currency).plainText : "")
        _currency = State(initialValue: base.currency)
        _payer = State(initialValue: base.payments.first?.participantId ?? participants.first!.id)
        _consumers = State(initialValue: Set(visible.count == 1 ? visible.map(\.id) : base.lines.first?.consumers.map(\.participantId) ?? visible.filter { !$0.isGuest }.map(\.id)))
        let exactLine = base.lines.count == 1 && base.lines[0].splitRule == .exact ? base.lines[0] : nil
        _exactMode = State(initialValue: visible.count > 1 && exactLine != nil)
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
    private var visibleParticipants: [Participant] { participants.filter { !$0.isGuest || includedGuests.contains($0.id) } }
    private var canSplit: Bool { visibleParticipants.count > 1 }
    private var timeZone: TimeZone { TimeZone(identifier: base.timeZone) ?? .current }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    AmountHeader(amount: $amount, currency: $currency, currencies: currencies, approx: approx, locked: isItemized, focus: $amountFocused)
                        .padding(.horizontal, Spacing.xs)
                    TextField("商户或事项", text: $merchant).modifier(CapsuleField())
                    if canSplit {
                        FormCard(title: "谁付的", onAddGuest: { guestEntry = .payer }) {
                            PeoplePicker(participants: visibleParticipants, selected: [payer], dimsUnselected: false) { payer = $0 }
                        }
                    }
                    if !canSplit && !isItemized {
                        Button("添加来宾", systemImage: "plus") { guestEntry = .split }.frame(minHeight: 44)
                    }
                    if isItemized { itemCards } else if canSplit { splitCard }
                    if !dayPlans.isEmpty { planCard }
                    metaChips
                    if expanded { details }
                }
                .padding(.horizontal, Spacing.l)
                .padding(.bottom, Spacing.xl)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.pageBackground)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", systemImage: "xmark", action: onCancel).disabled(saving) }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(isEditing ? "编辑消费" : "记一笔").font(.headline)
                        if !ledgerName.isEmpty { Text(ledgerName).font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel)) }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", systemImage: "checkmark", action: save)
                        .disabled(saving || merchant.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onChange(of: merchant) { _, name in
                guard !categoryTouched, base.category == nil else { return }
                category = CategoryPresets.preset(for: name)?.name ?? ""
            }
            .onAppear { if base.totalMinor == 0 { amountFocused = true } }
            .alert("没能保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
            .interactiveDismissDisabled(saving)
            .sheet(item: $guestEntry) { entry in
                GuestPickerView(participants: participants) { joinGuest($0, entry: entry) }
                    .presentationDetents([.medium])
                    .presentationBackground(Color.pageBackground)
            }
            .environment(\.locale, Locale(identifier: "zh-Hans"))
        }
    }

    private var pickedCategory: Binding<String> {
        Binding(get: { category }, set: { category = $0; categoryTouched = true })
    }

    private var approx: String? {
        guard currency != settlementCurrency, let rate = rates[currency], let money = Money(parsing: amount, currency: currency) else { return nil }
        return "≈ " + money.converted(to: settlementCurrency, rate: rate).formatted
    }

    private var splitHint: String {
        if exactMode, let remaining = exactRemaining {
            return remaining.minor == 0 ? "已分完" : remaining.minor > 0 ? "还差 \(remaining.formatted)" : "超出 \(Money(minor: -remaining.minor, currency: currency).formatted)"
        }
        guard !consumers.isEmpty else { return "至少选一人" }
        guard let total = Money(parsing: amount, currency: currency), total.minor > 0 else { return "\(consumers.count) 人均分" }
        return "\(consumers.count) 人均分 · 每人 \(Money(minor: total.minor / Int64(consumers.count), currency: currency).formatted)"
    }

    private var splitCard: some View {
        FormCard(title: "谁分摊", hint: splitHint, onAddGuest: { guestEntry = .split }) {
            if exactMode {
                ForEach(visibleParticipants) { participant in
                    HStack(spacing: Spacing.s) {
                        AvatarView(name: participant.name, avatar: participant.avatar, size: 28, isGuest: participant.isGuest)
                        Text(participant.name).accessibilityLabel(participant.name + (participant.isGuest ? "，来宾" : ""))
                        Spacer()
                        TextField("0", text: Binding(get: { exactAmounts[participant.id] ?? "" }, set: { exactAmounts[participant.id] = $0 }))
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                            .frame(width: 96).padding(.vertical, 5).padding(.horizontal, 8)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            } else {
                PeoplePicker(participants: visibleParticipants, selected: consumers, dimsUnselected: true) { id in
                    if consumers.contains(id) { consumers.remove(id) } else { consumers.insert(id) }
                }
            }
        }
    }

    private var itemCards: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            FormCard(title: "\(canSplit ? "商品分摊" : "商品明细") · \(itemLines.count) 项", onAddGuest: { guestEntry = .items }) {
                ForEach(itemLines.indices, id: \.self) { index in
                    let line = itemLines[index]
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        HStack {
                            Text(line.name)
                            if line.quantity > 1 { Text("× \(line.quantity)").foregroundStyle(Color(uiColor: .secondaryLabel)) }
                            Spacer()
                            Text(Money(minor: line.amountMinor, currency: currency).formatted).font(.system(.body, design: .rounded, weight: .semibold)).monospacedDigit()
                        }
                        if canSplit {
                            PeoplePicker(participants: visibleParticipants, selected: Set(line.consumers.map(\.participantId)), dimsUnselected: true, size: 30) { id in
                                var ids = Set(itemLines[index].consumers.map(\.participantId))
                                if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
                                setItemConsumers(index, ids: ids)
                            }
                            Text(itemSplitLabel(line)).font(.caption)
                                .foregroundStyle(line.consumers.isEmpty && line.splitRule != .proportional ? Color.orange : Color(uiColor: .secondaryLabel))
                        }
                    }
                    .padding(.vertical, Spacing.xs)
                    if index < itemLines.count - 1 { Divider() }
                }
                if canSplit {
                    Button(includedGuests.isEmpty ? "全部均分" : "本次 \(visibleParticipants.count) 人均分") {
                        for index in itemLines.indices { setItemConsumers(index, ids: Set(visibleParticipants.map(\.id))) }
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Color(uiColor: .label))
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    .padding(.top, Spacing.xs)
                }
            }
            if canSplit {
                FormCard(title: "每人应承担") {
                    if let totals = itemTotals {
                        ForEach(participants.filter { totals[$0.id, default: 0] != 0 }) { participant in
                            LabeledContent(participant.name, value: Money(minor: totals[participant.id, default: 0], currency: currency).formatted).monospacedDigit()
                        }
                    } else {
                        Label("还有商品待分配", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                    }
                }
            }
        }
    }

    private var dayPlans: [Plan] {
        Plan.choices(on: occurredAt, in: planTimeZone, plans: plans, keeping: planId)
    }

    private var planCard: some View {
        FormCard(title: "行程") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.s) {
                    planChip(nil, title: "无", kind: nil)
                    ForEach(dayPlans) { plan in planChip(plan.id, title: [plan.startTime, plan.title].compactMap { $0 }.joined(separator: " "), kind: plan.kind) }
                }
            }
            .scrollClipDisabled()
        }
    }

    private func planChip(_ id: EntityID?, title: String, kind: PlanKind?) -> some View {
        let on = planId == id
        return Button { planId = id } label: {
            HStack(spacing: Spacing.xs) {
                if let kind { MusubiIcon(symbol: PlanStyle.symbol(for: kind), size: 18).font(.caption).accessibilityHidden(true) }
                Text(title).lineLimit(1)
            }
            .font(.subheadline.weight(on ? .semibold : .regular))
            .padding(.horizontal, 12).frame(height: 34)
            .foregroundStyle(on ? Color.accentColor : Color(uiColor: .label))
            .background(on ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.06), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var timeText: String {
        let day = Calendar.current.isDateInToday(occurredAt) ? "今天" : occurredAt.formatted(.dateTime.month().day().locale(Locale(identifier: "zh-Hans")))
        return day + " " + occurredAt.formatted(.dateTime.hour().minute().locale(Locale(identifier: "zh-Hans")))
    }

    private var metaChips: some View {
        HStack(spacing: Spacing.s) {
            Menu {
                Picker("分类", selection: pickedCategory) {
                    Text("未分类").tag("")
                    ForEach(Self.categories, id: \.self) { Text($0).tag($0) }
                }
            } label: {
                MetaChip(title: category.isEmpty ? "未分类" : category, image: CategoryStyle.illustration(for: category))
            }
            Button { withAnimation { expanded = true } } label: { MetaChip(title: timeText) }
            Spacer(minLength: 0)
            Button { withAnimation { expanded.toggle() } } label: {
                MetaChip(title: expanded ? "收起" : "更多", tint: .accentColor)
            }
        }
        .buttonStyle(.plain)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            FormSectionTitle(text: "分类")
            FormCard { CategoryGrid(category: pickedCategory) }
            FormCard {
                DatePicker(spansDays ? "开始" : "时间", selection: $occurredAt)
                Divider()
                Toggle("跨天（住宿、租车）", isOn: $spansDays)
                if spansDays {
                    Divider()
                    DatePicker("结束", selection: $endsAt, in: occurredAt...)
                }
            }
            .environment(\.timeZone, timeZone)
            if canSplit && !isItemized {
                FormCard(title: "分摊方式") {
                    Picker("分摊方式", selection: $exactMode) {
                        Text("均分").tag(false)
                        Text("指定金额").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
            }
            FormCard {
                Toggle("标价币种不同", isOn: $hasOriginal)
                if hasOriginal {
                    Divider()
                    HStack {
                        TextField("标价金额", text: $originalAmount).keyboardType(.decimalPad).monospacedDigit()
                        Picker("标价币种", selection: $originalCurrency) {
                            ForEach(Set(currencies + [originalCurrency]).sorted(), id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                    }
                }
                Text("如支付宝按人民币扣款、小票标价日元。").font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
            }
            FormCard {
                TextField("备注", text: $note, axis: .vertical)
            }
        }
        .tint(.accentColor)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private func setItemConsumers(_ index: Int, ids: Set<EntityID>) {
        itemLines[index].splitRule = .weighted
        itemLines[index].consumers = participants.filter { ids.contains($0.id) }.map { ConsumerDraft($0.id) }
    }

    private func itemSplitLabel(_ line: LineDraft) -> String {
        if line.splitRule == .proportional { return "按商品金额比例分摊" }
        let names = participants.filter { person in line.consumers.contains { $0.participantId == person.id } }.map(\.name)
        if names.isEmpty { return "待分配" }
        let rule = line.splitRule == .exact ? "指定金额" : line.consumers.contains { $0.weight != 1 } ? "按份额" : names.count == 1 ? "独享" : "均分"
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
        draft.newGuests = newGuests
        draft.merchant = merchant.trimmingCharacters(in: .whitespaces)
        draft.category = category.isEmpty ? nil : category
        draft.note = note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : note
        draft.occurredAt = occurredAt
        draft.endsAt = spansDays ? endsAt : nil
        draft.currency = currency
        draft.planId = planId
        if hasOriginal {
            guard let original = Money(parsing: originalAmount, currency: originalCurrency) else { throw FormError("标价金额无效") }
            draft.original = original
        } else {
            draft.original = nil
        }
        let total: Int64
        if isItemized {
            guard itemLines.allSatisfy({ $0.splitRule == .proportional || !$0.consumers.isEmpty }) else {
                throw FormError("请为每件商品选分摊的人")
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
                guard !shares.isEmpty else { throw FormError("至少给一位分摊的人填金额") }
                guard exactRemaining?.minor == 0 else { throw FormError("每人金额合计需等于总额") }
                draft.lines = [LineDraft(name: draft.merchant, amountMinor: total, splitRule: .exact, consumers: shares)]
            } else {
                guard !consumers.isEmpty else { throw FormError("至少选一位分摊的人") }
                let ordered = participants.map(\.id).filter(consumers.contains)
                draft.lines = [LineDraft(name: draft.merchant, amountMinor: total, consumers: ordered.map { ConsumerDraft($0) })]
            }
        }
        let method = base.payments.first { $0.participantId == payer }?.method
        draft.payments = [PaymentDraft(payer, amountMinor: total, method: method)]
        return draft
    }

    private func joinGuest(_ guest: GuestDraft, entry: GuestEntry) {
        if !participants.contains(where: { $0.id == guest.id }) {
            newGuests.append(guest)
            participants.append(guest.participant(ledgerId: base.ledgerId, actorId: AppServices.store.actorId))
        }
        if participants.first(where: { $0.id == guest.id })?.isGuest == true { includedGuests.insert(guest.id) }
        switch entry {
        case .payer: payer = guest.id
        case .split: if !exactMode { consumers.insert(guest.id) }
        case .items: break
        }
    }
}

private struct FormError: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum ExpenseForm {
    @MainActor
    static func present(from presenter: UIViewController, ledger: Ledger, expenseId: EntityID? = nil, plan: Plan? = nil, draft: ExpenseDraft? = nil,
                        onSaved: @escaping (_ previous: EditableExpense?) -> Void = { _ in }, save: ((ExpenseDraft) async throws -> Void)? = nil) {
        let store = AppServices.store
        do {
            guard try !store.writer.read({ try LedgerStore.isLedgerReadOnly($0, ledgerId: ledger.id) }) else { throw SyncWriteError.ledgerReadOnly }
            let participants = try store.participants(ledgerId: ledger.id)
            guard !participants.isEmpty else { return }
            let editable = try expenseId.map { try store.editableExpense(id: $0) }
            let inUse = try store.writer.read { try LedgerStore.fetchCurrenciesInUse($0, ledgerId: ledger.id) }
            let planStart = plan.flatMap { $0.draft.startInstant(defaultTimeZone: ledger.timeZone ?? TimeZone.current.identifier) }
            let base = editable?.draft ?? draft ?? ExpenseDraft(
                ledgerId: ledger.id, merchant: plan?.title ?? "", occurredAt: planStart ?? .now, timeZone: plan.map { $0.timeZone ?? ledger.timeZone ?? TimeZone.current.identifier } ?? TimeZone.current.identifier,
                currency: ledger.defaultCurrency, lines: [],
                payments: [PaymentDraft(myParticipantId(ledger) ?? participants[0].id, amountMinor: 0)], planId: plan?.id
            )
            let plans = try store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: ledger.id) }
            let currencies = Set(CurrencyPresets.common + inUse + [ledger.defaultCurrency, ledger.settlementCurrency, base.currency]).sorted()
            var controller: UIViewController?
            let rates = try store.writer.read { try LedgerStore.fetchRates($0, ledgerId: ledger.id) }
            let form = ExpenseFormView(participants: participants, currencies: currencies, base: base, ledgerName: ledger.name,
                                       settlementCurrency: ledger.settlementCurrency,
                                       rates: Dictionary(rates.map { ($0.currency, $0.rate) }, uniquingKeysWith: { $1 }),
                                       plans: !ledger.isTrip ? [] : plans,
                                       planTimeZone: ledger.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current, isEditing: editable != nil) {
                controller?.dismiss(animated: true)
            } onSave: { draft in
                guard try await !store.writer.read({ try LedgerStore.isLedgerReadOnly($0, ledgerId: ledger.id) }) else { throw SyncWriteError.ledgerReadOnly }
                guard let controller, try await ExpenseRateCompletion.ensure(currency: draft.currency, ledgerId: ledger.id, from: controller) else { return }
                if let save {
                    try await save(draft)
                } else if let expenseId, let editable {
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
            let alert = UIAlertController(title: "没能打开", message: error.localizedDescription, preferredStyle: .alert)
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
