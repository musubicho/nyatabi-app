import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

struct ExpenseFormView: View {
    static let categories = CategoryPresets.all.map(\.id)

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
    @State private var split: FormSplit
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
    @State private var choosingCurrency = false
    @State private var payment: FormPayment
    @State private var recentCards: [PaymentCard] = []
    @State private var includedTax: String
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
            guard visible.count == 1, line.splitRule != .proportional else { return line }
            var line = line
            line.splitRule = .weighted
            line.consumers = [ConsumerDraft(visible[0].id)]
            return line
        })
        _merchant = State(initialValue: base.merchant)
        _amount = State(initialValue: base.totalMinor > 0 ? Money(minor: base.totalMinor, currency: base.currency).plainText : "")
        _currency = State(initialValue: base.currency)
        let payer = base.payments.first?.participantId ?? participants.first!.id
        _payer = State(initialValue: payer)
        _split = State(initialValue: FormSplit(line: visible.count == 1 ? nil : base.lines.first, payer: payer,
                                               fallback: visible.count == 1 ? visible.map(\.id) : visible.filter { !$0.isGuest }.map(\.id)))
        let exactLine = base.lines.count == 1 && base.lines[0].splitRule == .exact ? base.lines[0] : nil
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
        _payment = State(initialValue: FormPayment(base.payments.first))
        _includedTax = State(initialValue: base.includedTaxMinor.map { Money(minor: $0, currency: base.currency).plainText } ?? "")
    }

    private var isItemized: Bool { base.lines.count > 1 || base.lines.first.map { $0.name != base.merchant || $0.quantity > 1 } == true }
    private var visibleParticipants: [Participant] { participants.filter { !$0.isGuest || includedGuests.contains($0.id) } }
    private var canSplit: Bool { visibleParticipants.count > 1 }
    private var timeZone: TimeZone { TimeZone(identifier: base.timeZone) ?? .current }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    AmountHeader(amount: $amount, currency: $currency, currencies: currencies, approx: approx, locked: isItemized, focus: $amountFocused) { choosingCurrency = true }
                        .padding(.horizontal, Spacing.xs)
                    TextField("Merchant or item", text: $merchant).modifier(CapsuleField())
                    if canSplit {
                        FormCard(title: String(localized: "Paid By"), onAddGuest: { guestEntry = .payer }) {
                            PeoplePicker(participants: visibleParticipants, selected: [payer], dimsUnselected: false) { payer = $0 }
                        }
                    }
                    if !canSplit && !isItemized {
                        Button("Add Guest", systemImage: "plus") { guestEntry = .split }.frame(minHeight: 44)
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
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark", action: onCancel).disabled(saving) }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(isEditing ? "Edit Expense" : "Add Expense").font(.headline)
                        if !ledgerName.isEmpty { Text(ledgerName).font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel)) }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", action: save)
                        .disabled(saving || merchant.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onChange(of: merchant) { _, name in
                guard !categoryTouched, base.category == nil else { return }
                category = CategoryPresets.preset(for: name)?.id ?? ""
            }
            .navigationDestination(isPresented: $choosingCurrency) { CurrencyPickerView(selection: $currency) }
            .onChange(of: payer) { _, id in
                split.setPayer(id, order: participants.map(\.id))
                payment.payerChanged()
            }
            .task(id: payer) { recentCards = (try? AppServices.store.writer.read { try LedgerStore.fetchRecentCards($0, participantId: payer) }) ?? [] }
            .onAppear { if base.totalMinor == 0 { amountFocused = true } }
            .alert("Couldn't save", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
            .interactiveDismissDisabled(saving)
            .sheet(item: $guestEntry) { entry in
                GuestPickerView(participants: participants) { joinGuest($0, entry: entry) }
                    .presentationDetents([.medium])
                    .presentationBackground(Color.pageBackground)
            }
        }
    }

    private var pickedCategory: Binding<String> {
        Binding(get: { category }, set: { category = $0; categoryTouched = true })
    }

    private var approx: String? {
        guard currency != settlementCurrency, let rate = rates[currency], let money = Money(parsing: amount, currency: currency) else { return nil }
        return "≈ " + money.converted(to: settlementCurrency, rate: rate).formatted
    }

    private var splitCard: some View {
        ExpenseSplitCard(split: $split, exactAmounts: $exactAmounts, participants: visibleParticipants, order: participants.map(\.id),
                         total: Money(parsing: amount, currency: currency), exactRemaining: exactRemaining) { guestEntry = .split }
    }

    private var itemCards: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            FormCard(title: canSplit ? String(localized: "Item Splits · \(itemLines.count)") : String(localized: "Items · \(itemLines.count)"), onAddGuest: { guestEntry = .items }) {
                ForEach(itemLines.indices, id: \.self) { index in
                    let line = itemLines[index]
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        HStack {
                            Text(line.kind == .tax ? String(localized: "Tax (added)") : line.name)
                            if line.quantity > 1 { Text("× \(line.quantity)").foregroundStyle(Color(uiColor: .secondaryLabel)) }
                            Spacer()
                            Text(Money(minor: line.amountMinor, currency: currency).formatted).font(.system(.body, design: .rounded, weight: .semibold)).monospacedDigit()
                        }
                        if canSplit {
                            if line.splitRule != .proportional {
                                PeoplePicker(participants: visibleParticipants, selected: Set(line.consumers.map(\.participantId)), dimsUnselected: true, size: 30) { id in
                                    var ids = Set(itemLines[index].consumers.map(\.participantId))
                                    if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
                                    setItemConsumers(index, ids: ids)
                                }
                            }
                            Text(itemSplitLabel(line)).font(.caption)
                                .foregroundStyle(line.consumers.isEmpty && line.splitRule != .proportional ? Color.orange : Color(uiColor: .secondaryLabel))
                        }
                    }
                    .padding(.vertical, Spacing.xs)
                    if index < itemLines.count - 1 { Divider() }
                }
                if canSplit {
                    Button(includedGuests.isEmpty ? "Split All Evenly" : "Split Evenly by \(visibleParticipants.count)") {
                        for index in itemLines.indices where itemLines[index].splitRule != .proportional { setItemConsumers(index, ids: Set(visibleParticipants.map(\.id))) }
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Color(uiColor: .label))
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    .padding(.top, Spacing.xs)
                }
            }
            if canSplit {
                FormCard(title: String(localized: "Each person's share")) {
                    if let totals = itemTotals {
                        ForEach(participants.filter { totals[$0.id, default: 0] != 0 }) { participant in
                            LabeledContent(participant.name, value: Money(minor: totals[participant.id, default: 0], currency: currency).formatted).monospacedDigit()
                        }
                    } else {
                        Label("Some items aren't assigned yet", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                    }
                }
            }
        }
    }

    private var dayPlans: [Plan] {
        Plan.choices(on: occurredAt, in: planTimeZone, plans: plans, keeping: planId)
    }

    private var planCard: some View {
        FormCard(title: String(localized: "Plan")) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.s) {
                    planChip(nil, title: String(localized: "None"), kind: nil)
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
        let day = Calendar.current.isDateInToday(occurredAt) ? String(localized: "Today") : occurredAt.formatted(.dateTime.month().day())
        return day + " " + occurredAt.formatted(.dateTime.hour().minute())
    }

    private var metaChips: some View {
        HStack(spacing: Spacing.s) {
            Menu {
                Picker("Category", selection: pickedCategory) {
                    Text("Uncategorized").tag("")
                    ForEach(Self.categories, id: \.self) { Text(CategoryPresets.displayName(for: $0) ?? $0).tag($0) }
                }
            } label: {
                MetaChip(title: category.isEmpty ? String(localized: "Uncategorized") : CategoryPresets.displayName(for: category) ?? category, image: CategoryStyle.illustration(for: category))
            }
            Button { withAnimation { expanded = true } } label: { MetaChip(title: timeText) }
            Spacer(minLength: 0)
            Button { withAnimation { expanded.toggle() } } label: {
                MetaChip(title: expanded ? String(localized: "Collapse") : String(localized: "More"), tint: .accentColor)
            }
        }
        .buttonStyle(.plain)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            FormSectionTitle(text: String(localized: "Payment Method"))
            ExpensePaymentCard(payment: $payment, recent: recentCards, payerName: participants.first { $0.id == payer }?.name ?? "")
            FormSectionTitle(text: String(localized: "Category"))
            FormCard { CategoryGrid(category: pickedCategory) }
            FormCard {
                DatePicker(spansDays ? "Start" : "Time", selection: $occurredAt)
                Divider()
                Toggle("Spans days (lodging, car rental)", isOn: $spansDays)
                if spansDays {
                    Divider()
                    DatePicker("End", selection: $endsAt, in: occurredAt...)
                }
            }
            .environment(\.timeZone, timeZone)
            FormCard {
                Toggle("Listed in another currency", isOn: $hasOriginal)
                if hasOriginal {
                    Divider()
                    HStack {
                        TextField("Listed amount", text: $originalAmount).keyboardType(.decimalPad).monospacedDigit()
                        Picker("Listed currency", selection: $originalCurrency) {
                            ForEach(Set(currencies + [originalCurrency]).sorted(), id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                    }
                }
                Text("For example, Alipay charges in CNY while the receipt is in JPY.").font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
            }
            FormSectionTitle(text: String(localized: "Tax"))
            IncludedTaxCard(text: $includedTax)
            FormCard {
                TextField("Note", text: $note, axis: .vertical)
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
        if line.splitRule == .proportional { return String(localized: "Split in proportion to item prices") }
        let names = participants.filter { person in line.consumers.contains { $0.participantId == person.id } }.map(\.name)
        if names.isEmpty { return String(localized: "Not assigned") }
        let rule = line.splitRule == .exact ? String(localized: "By Amount") : line.consumers.contains { $0.weight != 1 } ? String(localized: "By Share") : names.count == 1 ? String(localized: "Solo") : String(localized: "Evenly")
        return names.formatted(.list(type: .and)) + " · " + rule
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
            catch { self.error = NetworkFailure.message(error) }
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
            guard let original = Money(parsing: originalAmount, currency: originalCurrency) else { throw FormError("Invalid listed amount") }
            draft.original = original
        } else {
            draft.original = nil
        }
        let total: Int64
        if isItemized {
            guard itemLines.allSatisfy({ $0.splitRule == .proportional || !$0.consumers.isEmpty }) else {
                throw FormError("Choose who shares each item")
            }
            draft.lines = itemLines
            total = draft.totalMinor
        } else {
            guard let money = Money(parsing: amount, currency: currency) else { throw FormError("Invalid amount") }
            total = money.minor
            if split.mode == .exact {
                var shares: [ConsumerDraft] = []
                for participant in participants {
                    let text = (exactAmounts[participant.id] ?? "").trimmingCharacters(in: .whitespaces)
                    guard !text.isEmpty, text != "0" else { continue }
                    guard let share = Money(parsing: text, currency: currency) else { throw FormError("Invalid amount for \(participant.name)") }
                    shares.append(ConsumerDraft(participant.id, exactMinor: share.minor))
                }
                guard !shares.isEmpty else { throw FormError("Enter an amount for at least one person") }
                guard exactRemaining?.minor == 0 else { throw FormError("Everyone's amounts must add up to the total") }
                draft.lines = [LineDraft(name: draft.merchant, amountMinor: total, splitRule: .exact, consumers: shares)]
            } else {
                guard !split.present.isEmpty else { throw FormError("Choose at least one person to share it") }
                guard let consumers = split.consumers(order: participants.map(\.id)) else { throw FormError("Choose who is being treated") }
                draft.lines = [LineDraft(name: draft.merchant, amountMinor: total, consumers: consumers)]
            }
        }
        let tax = includedTax.trimmingCharacters(in: .whitespaces)
        if tax.isEmpty || tax.range(of: #"^0+(\.0+)?$"#, options: .regularExpression) != nil {
            draft.includedTaxMinor = nil
        } else {
            guard let money = Money(parsing: tax, currency: currency) else { throw FormError("Invalid tax amount") }
            let items = draft.lines.filter { $0.kind == .item }.reduce(0) { $0 + $1.amountMinor }
            guard money.minor <= items else { throw FormError("Tax can't be more than the amount") }
            draft.includedTaxMinor = money.minor
        }
        do { draft.payments = [try payment.draft(payer: payer, amountMinor: total, base: base.payments.first)] }
        catch { throw FormError("Enter all 4 digits of the card") }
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
        case .split: if split.mode != .exact, !split.present.contains(guest.id) { split.toggle(guest.id, order: participants.map(\.id)) }
        case .items: break
        }
    }
}

private struct FormError: LocalizedError {
    var errorDescription: String?
    init(_ message: LocalizedStringResource) { errorDescription = String(localized: message) }
}

enum ExpenseForm {
    @MainActor
    static func present(from presenter: UIViewController, ledger: Ledger, expenseId: EntityID? = nil, plan: Plan? = nil, draft: ExpenseDraft? = nil,
                        onSaved: @escaping (_ previous: EditableExpense?) -> Void = { _ in }, save: ((ExpenseDraft) async throws -> Void)? = nil) {
        if LedgerAccess.shared.isLocked(ledger.id) {
            presenter.withLedgerAccess(ledger.id) {
                present(from: presenter, ledger: ledger, expenseId: expenseId, plan: plan, draft: draft, onSaved: onSaved, save: save)
            }
            return
        }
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
            controller = ExpenseFormViewController(rootView: form)
            presenter.present(controller!, animated: true)
        } catch {
            let alert = UIAlertController(title: String(localized: "Couldn't open"), message: NetworkFailure.message(error), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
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

final class ExpenseFormViewController: UIHostingController<ExpenseFormView>, LedgerProtectedScreen {
    var protectedLedgerIds: Set<EntityID> { [rootView.base.ledgerId] }
}
