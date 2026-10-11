import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

@MainActor @Observable
final class LedgerSettingsModel {
    struct Snapshot: Equatable {
        var ledger: Ledger?
        var participants: [Participant] = []
        var rates: [ExchangeRate] = []
        var inUse: [String] = []
        var isReadOnly = false
        var planCount = 0
        var balances: [SettlementRow] = []
        var missingRates: [String] = []
        var guestExpenseCounts: [EntityID: Int] = [:]
    }

    let ledgerId: EntityID
    private(set) var snapshot = Snapshot()
    private(set) var fetching = false
    var message: String?
    @ObservationIgnored private var observation: AnyDatabaseCancellable?

    init(ledgerId: EntityID) {
        self.ledgerId = ledgerId
        let store = AppServices.store
        observation = ValueObservation.tracking { db in
            let balances = try LedgerStore.fetchSettlement(db, ledgerId: ledgerId)
            let counts = try Row.fetchAll(db, sql: """
                SELECT participantId, COUNT(DISTINCT expenseId) AS count FROM (
                    SELECT c.participantId, e.id AS expenseId FROM expense e
                    JOIN expenseLine l ON l.expenseId = e.id JOIN lineConsumer c ON c.lineId = l.id
                    WHERE e.ledgerId = ?1 AND e.deletedAt IS NULL
                    UNION ALL
                    SELECT p.participantId, e.id AS expenseId FROM expense e
                    JOIN expensePayment p ON p.expenseId = e.id WHERE e.ledgerId = ?1 AND e.deletedAt IS NULL
                ) GROUP BY participantId
                """, arguments: [ledgerId])
            return Snapshot(
                ledger: try Ledger.fetchOne(db, key: ledgerId),
                participants: try Participant.filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil).order(Column("createdAt")).fetchAll(db),
                rates: try LedgerStore.fetchRates(db, ledgerId: ledgerId),
                inUse: try LedgerStore.fetchCurrenciesInUse(db, ledgerId: ledgerId),
                isReadOnly: try LedgerStore.isLedgerReadOnly(db, ledgerId: ledgerId),
                planCount: try LedgerStore.fetchPlans(db, ledgerId: ledgerId).count,
                balances: balances.rows, missingRates: balances.missingRates,
                guestExpenseCounts: Dictionary(uniqueKeysWithValues: counts.map { row -> (EntityID, Int) in (row["participantId"], row["count"]) })
            )
        }.start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] in self?.snapshot = $0 }
    }

    var settlement: String { snapshot.ledger?.settlementCurrency ?? "" }

    var foreignCurrencies: [String] {
        Set(snapshot.inUse + snapshot.rates.map(\.currency)).subtracting([settlement]).sorted()
    }

    func rate(for currency: String) -> ExchangeRate? {
        snapshot.rates.first { $0.currency == currency }
    }

    func setSettlement(_ currency: String) {
        guard currency != settlement else { return }
        try? AppServices.store.setSettlementCurrency(ledgerId: ledgerId, currency: currency)
        message = nil
    }

    var dates: (start: Date, end: Date)? {
        guard let start = snapshot.ledger?.startsOn.flatMap(Self.date), let end = snapshot.ledger?.endsOn.flatMap(Self.date) else { return nil }
        return (start, end)
    }

    func setDates(_ dates: (start: Date, end: Date)?) {
        do {
            try AppServices.store.setLedgerDates(id: ledgerId, startsOn: dates.map { Self.day($0.start) }, endsOn: dates.map { Self.day(max($0.start, $0.end)) })
            message = nil
        } catch {
            message = NetworkFailure.message(error)
        }
    }

    var timeZone: String { snapshot.ledger?.timeZone ?? TimeZone.current.identifier }

    func setTimeZone(_ identifier: String) {
        do {
            try AppServices.store.setLedgerTimeZone(id: ledgerId, timeZone: identifier)
            message = nil
        } catch {
            message = NetworkFailure.message(error)
        }
    }

    private static func day(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private static func date(_ day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    func setManualRate(_ currency: String, _ rate: Decimal?) {
        guard let rate, rate > 0, rate != self.rate(for: currency)?.rate else { return }
        try? AppServices.store.setRates(ledgerId: ledgerId, [currency: rate], source: .manual)
    }

    func fetchRates() async {
        let store = AppServices.store
        let wanted = foreignCurrencies
        guard !wanted.isEmpty else { return }
        fetching = true
        defer { fetching = false }
        do {
            let result = try await ExchangeRateFetcher.fetch(settlement: settlement, currencies: wanted)
            try store.setRates(ledgerId: ledgerId, result.rates, source: .fetched, asOf: result.asOf)
            let skipped = wanted.filter { result.rates[$0] == nil }
            message = skipped.isEmpty ? nil : String(localized: "The European Central Bank has no rate for \(skipped.formatted(.list(type: .and))). Please enter it manually.")
        } catch {
            message = NetworkFailure.message(error)
        }
    }
}

struct LedgerSettingsView: View {
    @State var model: LedgerSettingsModel
    @State private var memories: LedgerMemberMemories?
    @State private var participantName = ""
    @State private var participantError: String?
    @State private var choosingSettlement = false

    var body: some View {
        let snapshot = model.snapshot
        let settlement = snapshot.ledger?.settlementCurrency ?? ""
        Form {
            Section {
                ForEach(snapshot.participants.filter { !$0.isGuest }) { participant in
                    participantRow(participant)
                }
                TextField("New member's name", text: $participantName)
                Button("Add Member") {
                    do {
                        try AppServices.store.addParticipant(ledgerId: model.ledgerId, name: participantName)
                        participantName = ""
                        participantError = nil
                    } catch {
                        participantError = NetworkFailure.message(error)
                    }
                }
                .disabled(participantName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let participantError { Text(participantError).foregroundStyle(.red) }
                if let error = memories?.error { Text(error).foregroundStyle(.red) }
            } header: {
                Text(snapshot.ledger?.isTrip == true ? "Companions" : "Members")
            } footer: {
                if memories?.isAvailable == true {
                    Text("Companions' food restrictions, allergies, or health mentioned in chat are saved here. All members can see them, and any member can delete them.")
                }
            }
            .listRowBackground(Color.cardBackground)
            if snapshot.participants.contains(where: \.isGuest) {
                Section {
                    ForEach(snapshot.participants.filter(\.isGuest)) { participant in
                        participantRow(participant)
                    }
                } header: {
                    Text("Guests")
                } footer: {
                    Text("Guests only share the expenses they're selected for. Make one a companion and new expenses include them by default; recorded ones don't change.")
                }
                .listRowBackground(Color.cardBackground)
            }
            LedgerDatesSection(model: model)
            if let ledger = snapshot.ledger, ledger.isTrip {
                CompanionShareSection(ledgerId: ledger.id)
                if BillingModel.shared.isPro { TripFootprintSection(ledgerId: ledger.id) }
            }
            Section {
                Button { choosingSettlement = true } label: {
                    LabeledContent("Settlement Currency") {
                        HStack(spacing: Spacing.xs) {
                            Text(CurrencyPresets.label(settlement))
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                }
                .foregroundStyle(Color(uiColor: .label))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Settlement Currency")
                .accessibilityValue(CurrencyPresets.label(settlement))
                .accessibilityAddTraits(.isButton)
                .sheet(isPresented: $choosingSettlement) {
                    NavigationStack {
                        CurrencyPickerView(selection: Binding(get: { settlement }, set: { model.setSettlement($0) }))
                    }
                    .presentationBackground(Color.pageBackground)
                }
            } footer: {
                Text("Balances are converted to this currency. Changing it clears existing exchange rates.")
            }
            .listRowBackground(Color.cardBackground)
            Section {
                ForEach(model.foreignCurrencies, id: \.self) { currency in
                    RateRow(currency: currency, settlement: settlement, rate: snapshot.rates.first { $0.currency == currency }) {
                        guard model.settlement == settlement else { return }
                        model.setManualRate(currency, $0)
                    }
                }
                Button {
                    Task { await model.fetchRates() }
                } label: {
                    HStack {
                        Text("Update Rates")
                        if model.fetching {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(model.fetching || model.foreignCurrencies.isEmpty)
            } header: {
                Text("Exchange Rates")
            } footer: {
                Text(model.message ?? String(localized: "Rates don't update automatically. Tap Update Rates to fetch them once from the European Central Bank; you can still edit them afterward."))
            }
            .listRowBackground(Color.cardBackground)
            LedgerLockSection(ledgerId: model.ledgerId)
        }
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
        .disabled(snapshot.isReadOnly)
        .task {
            let loaded = memories ?? LedgerMemberMemories(ledgerId: model.ledgerId)
            memories = loaded
            await loaded.load()
        }
    }

    private func participantRow(_ participant: Participant) -> some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            AvatarView(name: participant.name, avatar: participant.avatar, size: 32, isGuest: participant.isGuest)
            VStack(alignment: .leading, spacing: 6) {
                Text(participant.name).frame(minHeight: 32)
                if participant.isGuest {
                    let net = model.snapshot.balances.first { $0.participantId == participant.id }?.net
                    let status = !model.snapshot.missingRates.isEmpty ? String(localized: "Exchange rate missing") : net.map { money in
                        money.minor == 0 ? String(localized: "Settled up") : money.minor > 0 ? String(localized: "Owed \(Money(minor: abs(money.minor), currency: money.currency).formatted)") : String(localized: "Owes \(Money(minor: abs(money.minor), currency: money.currency).formatted)")
                    } ?? String(localized: "Settled up")
                    Text("In \(model.snapshot.guestExpenseCounts[participant.id, default: 0]) expenses · \(status)")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                if let memories, memories.isAvailable {
                    MemberMemoryChips(memories: memories.byParticipant[participant.id] ?? [], isMe: memories.me == participant.id) { memory in
                        Task { await memories.forget(memory) }
                    }
                }
            }
            if participant.isGuest {
                Spacer()
                Menu {
                    Button("Make Companion") {
                        do {
                            try AppServices.store.setParticipantGuest(id: participant.id, isGuest: false)
                            participantError = nil
                        } catch { participantError = NetworkFailure.message(error) }
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("How \(participant.name) takes part")
            }
        }
    }
}

private struct RateRow: View {
    var currency: String
    var settlement: String
    var rate: ExchangeRate?
    var onCommit: (Decimal?) -> Void
    @State private var text = ""
    @State private var originalText = ""
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("1 \(currency) =")
                TextField("Not set", text: $text)
                    .focused($editing)
                    .accessibilityLabel("\(currency) to \(settlement) exchange rate")
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                Text(settlement)
                    .foregroundStyle(.secondary)
            }
            Text(sourceLabel)
                .font(.caption)
                .foregroundStyle(rate == nil ? .orange : .secondary)
        }
        .onAppear { text = displayRate(rate?.rate) }
        .onChange(of: rate?.rate) { _, new in
            if !editing { text = displayRate(new) }
        }
        .onChange(of: editing) { _, focused in
            if focused {
                text = rate?.rate.description ?? ""
                originalText = text
            } else {
                finishEditing()
            }
        }
        .onDisappear { if editing { finishEditing() } }
    }

    private func finishEditing() {
        if text != originalText, let value = ExchangeRateFetcher.manualRate(text) {
            onCommit(value)
            text = displayRate(value)
        } else {
            text = displayRate(rate?.rate)
        }
        originalText = text
    }

    private func displayRate(_ value: Decimal?) -> String {
        value?.formatted(.number.precision(.significantDigits(1...4)).grouping(.never)) ?? ""
    }

    private var sourceLabel: String {
        guard let rate else { return String(localized: "Rate missing. This currency isn't included in balances yet.") }
        switch rate.source {
        case .fetched: return String(localized: "European Central Bank · \(rate.asOf ?? "")")
        case .manual: return String(localized: "Manual")
        }
    }
}

final class LedgerSettingsViewController: UIHostingController<LedgerSettingsView> {
    init(ledgerId: EntityID) {
        let model = LedgerSettingsModel(ledgerId: ledgerId)
        super.init(rootView: LedgerSettingsView(model: model))
        navigationItem.largeTitleDisplayMode = .never
        followNoun(of: model)
    }

    private func followNoun(of model: LedgerSettingsModel) {
        title = (withObservationTracking { model.snapshot.ledger?.isTrip } onChange: { [weak self] in
            Task { @MainActor in self?.followNoun(of: model) }
        }) == true ? String(localized: "Trip Settings") : String(localized: "Ledger Settings")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
