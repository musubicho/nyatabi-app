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
            Snapshot(
                ledger: try Ledger.fetchOne(db, key: ledgerId),
                participants: try Participant.filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil).order(Column("createdAt")).fetchAll(db),
                rates: try LedgerStore.fetchRates(db, ledgerId: ledgerId),
                inUse: try LedgerStore.fetchCurrenciesInUse(db, ledgerId: ledgerId),
                isReadOnly: try LedgerStore.isLedgerReadOnly(db, ledgerId: ledgerId)
            )
        }.start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] in self?.snapshot = $0 }
    }

    var settlement: String { snapshot.ledger?.settlementCurrency ?? "" }

    var foreignCurrencies: [String] {
        Set(snapshot.inUse + snapshot.rates.map(\.currency)).subtracting([settlement]).sorted()
    }

    var settlementOptions: [String] {
        Set(snapshot.inUse + [settlement, "CNY", "USD", "JPY", "HKD", "EUR"]).sorted()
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
            message = error.localizedDescription
        }
    }

    var timeZone: String { snapshot.ledger?.timeZone ?? TimeZone.current.identifier }

    func setTimeZone(_ identifier: String) {
        do {
            try AppServices.store.setLedgerTimeZone(id: ledgerId, timeZone: identifier)
            message = nil
        } catch {
            message = error.localizedDescription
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
        let wanted = foreignCurrencies
        guard !wanted.isEmpty else { return }
        fetching = true
        defer { fetching = false }
        do {
            let result = try await ExchangeRateFetcher.fetch(settlement: settlement, currencies: wanted)
            try AppServices.store.setRates(ledgerId: ledgerId, result.rates, source: .fetched, asOf: result.asOf)
            let skipped = wanted.filter { result.rates[$0] == nil }
            message = skipped.isEmpty ? nil : "数据源不支持 \(skipped.joined(separator: "、"))，请手动填写"
        } catch {
            message = error.localizedDescription
        }
    }
}

struct LedgerSettingsView: View {
    @State var model: LedgerSettingsModel
    @State private var memories: LedgerMemberMemories?
    @State private var participantName = ""
    @State private var participantError: String?

    var body: some View {
        let snapshot = model.snapshot
        let settlement = snapshot.ledger?.settlementCurrency ?? ""
        Form {
            Section {
                ForEach(snapshot.participants) { participant in
                    HStack(alignment: .top, spacing: Spacing.m) {
                        AvatarView(name: participant.name, avatar: participant.avatar, size: 32)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(participant.name).frame(minHeight: 32)
                            if let memories, memories.isAvailable {
                                MemberMemoryChips(memories: memories.byParticipant[participant.id] ?? [], isMe: memories.me == participant.id) { memory in
                                    Task { await memories.forget(memory) }
                                }
                            }
                        }
                    }
                }
                TextField("新成员名字", text: $participantName)
                Button("添加成员") {
                    do {
                        try AppServices.store.addParticipant(ledgerId: model.ledgerId, name: participantName)
                        participantName = ""
                        participantError = nil
                    } catch {
                        participantError = error.localizedDescription
                    }
                }
                .disabled(participantName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let participantError { Text(participantError).foregroundStyle(.red) }
                if let error = memories?.error { Text(error).foregroundStyle(.red) }
            } header: {
                Text("成员")
            } footer: {
                if memories?.isAvailable == true {
                    Text("在聊天里提到同行人的忌口、过敏或身体状况，会记在这个账本里。账本成员都能看到，谁都可以忘记。")
                }
            }
            .listRowBackground(Color.cardBackground)
            Section {
                Toggle("设置起止日期", isOn: Binding(get: { model.dates != nil }, set: { on in
                    let today = Calendar.current.startOfDay(for: .now)
                    model.setDates(on ? (today, today) : nil)
                }))
                .tint(.accentColor)
                if let dates = model.dates {
                    DatePicker("开始", selection: Binding(get: { dates.start }, set: { model.setDates(($0, max($0, dates.end))) }), displayedComponents: .date)
                    DatePicker("结束", selection: Binding(get: { dates.end }, set: { model.setDates((dates.start, $0)) }), in: dates.start..., displayedComponents: .date)
                    Picker("时区", selection: Binding(get: { model.timeZone }, set: { model.setTimeZone($0) })) {
                        ForEach(Array(Set(PlanFormView.zones + [model.timeZone, TimeZone.current.identifier])).sorted(), id: \.self) {
                            Text(PlanFormView.zoneName($0)).tag($0)
                        }
                    }
                }
            } header: {
                Text("日期")
            } footer: {
                Text("设了起止日期的账本是旅行账本，首页和账本页会显示第几天。时区用来安排行程的当地时间。")
            }
            .listRowBackground(Color.cardBackground)
            .environment(\.locale, Locale(identifier: "zh-Hans"))
            Section {
                Picker("结算币种", selection: Binding(get: { settlement }, set: { model.setSettlement($0) })) {
                    ForEach(model.settlementOptions, id: \.self) { Text($0).tag($0) }
                }
            } footer: {
                Text("余额统一折算成结算币种。切换后原有汇率会清空。")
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
                        Text("更新汇率")
                        if model.fetching {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(model.fetching || model.foreignCurrencies.isEmpty)
            } header: {
                Text("汇率")
            } footer: {
                Text(model.message ?? "汇率不会自动更新。点「更新汇率」从欧洲央行数据拉取一次，之后仍可手改。")
            }
            .listRowBackground(Color.cardBackground)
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
                TextField("未设置", text: $text)
                    .focused($editing)
                    .accessibilityLabel("\(currency) 兑 \(settlement) 汇率")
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
        guard let rate else { return "缺少汇率，余额暂不计入该币种" }
        switch rate.source {
        case .fetched: return "欧洲央行 · \(rate.asOf ?? "")"
        case .manual: return "手动"
        }
    }
}

final class LedgerSettingsViewController: UIHostingController<LedgerSettingsView> {
    init(ledgerId: EntityID) {
        super.init(rootView: LedgerSettingsView(model: LedgerSettingsModel(ledgerId: ledgerId)))
        title = "账本设置"
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
