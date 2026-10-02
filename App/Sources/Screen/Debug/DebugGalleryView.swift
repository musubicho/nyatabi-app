#if DEBUG
import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI

enum DebugGallery: String, CaseIterable, Identifiable {
    case balance = "gallery-balance"
    case expenseRow = "gallery-expense-row"
    case proposal = "gallery-proposal"
    case chat = "gallery-chat"
    case mapPreview = "gallery-map-preview"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .balance: "余额卡片"
        case .expenseRow: "消费行"
        case .proposal: "记账卡片"
        case .chat: "聊天气泡"
        case .mapPreview: "地图预览卡片"
        }
    }

    var symbol: String {
        switch self {
        case .balance: "yensign.circle"
        case .expenseRow: "list.bullet.rectangle"
        case .proposal: "square.and.pencil"
        case .chat: "bubble.left.and.bubble.right"
        case .mapPreview: "map"
        }
    }
}

struct DebugGalleryView: View {
    var gallery: DebugGallery
    var fixtures: DebugFixtures?

    var body: some View {
        if let fixtures {
            List { content(fixtures) }
                .listStyle(.insetGrouped)
        } else {
            ContentUnavailableView("没有账本数据", systemImage: "tray", description: Text("先在调试页「重置示例数据」"))
        }
    }

    @ViewBuilder
    private func content(_ f: DebugFixtures) -> some View {
        switch gallery {
        case .balance:
            Section("正常") { BalanceCardView(settlement: f.settlement, myParticipantId: f.me) }
            Section("缺少汇率") { BalanceCardView(settlement: f.settlement.with { $0.missingRates = ["USD", "HKD"] }, myParticipantId: f.me) }
            Section("我应收") { BalanceCardView(settlement: f.settlement, myParticipantId: f.settlement.rows.max { $0.net.minor < $1.net.minor }?.participantId) }
            Section("全部结清") {
                BalanceCardView(settlement: f.settlement.with { s in s.rows = s.rows.map { row in var row = row; row.net.minor = 0; return row } }, myParticipantId: f.me)
            }
            Section("空账本") { BalanceCardView(settlement: Settlement(currency: "CNY", rows: [], missingRates: []), myParticipantId: nil) }
        case .expenseRow:
            Section("多人 / 个人 / 外币") {
                ForEach(f.rows, id: \.id) { ExpenseRowView(row: $0) }
            }
            if let first = f.rows.first {
                Section("超长商户名") {
                    ExpenseRowView(row: first.with { $0.merchant = "ごちそう焼むすび おにまる 京都四条河原町店 特別限定セット 期間限定" })
                }
                Section("0 人承担") {
                    ExpenseRowView(row: first.with { $0.consumerCount = 0 })
                }
            }
        case .proposal:
            ForEach(DebugFixtures.proposals, id: \.title) { sample in
                Section(sample.title) {
                    ProposalCardView(
                        state: sample.state,
                        preview: ProposalPreview.make(payload: sample.payload(f), createdAt: .now, ledger: f.ledger, store: AppServices.store),
                        onAccept: {}, onDismiss: {}, onOpen: {}
                    )
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                    .listRowBackground(Color.clear)
                }
            }
        case .chat:
            Section("用户") {
                UserBubbleView(text: "晚饭 9700 日元，百合付的，四人分")
                UserBubbleView(text: "短")
            }
            Section("新旅行卡片") {
                LedgerProposalCardView(state: .pending, proposal: try? JSONDecoder().decode(LedgerProposal.self, from: Data("""
                    {"name":"冲绳 5 日","members":["阿猫","小林"],"currency":"JPY","settlementCurrency":"CNY","startsOn":"2026-10-12","endsOn":"2026-10-16","cover":"beach"}
                    """.utf8)), onAccept: {}, onRevise: {}, onOpen: {})
            }
            Section("助手") {
                VStack(spacing: 4) {
                    AssistantBubbleView(text: "这周一共 **38,200 円**", isLast: false)
                    AssistantBubbleView(text: "大头是周二的温泉旅馆，占了一半多", isFirst: false, isLast: false)
                    AssistantBubbleView(text: "剩下主要是吃饭和电车", isFirst: false)
                }
                AssistantBubbleView(text: "按类别：\n- 住宿 24000\n- 餐饮 6400")
            }
            Section("失败") {
                FailedMessageView(segments: [], error: "HTTP 401: invalid api key", onRetry: {})
                FailedMessageView(segments: ["已经输出的一部分内容……"], error: "已停止", onRetry: {})
                FailedMessageView(segments: [], error: "compactionInvalid", onRetry: {})
            }
            Section("状态") {
                AgentStatusView(status: .thinking)
                AgentStatusView(status: .compacting)
                AgentStatusView(status: .working("正在生成记账卡片…"))
                CompactionDividerView()
            }
            Section("记忆") {
                UserBubbleView(text: "我不吃牛肉，Alice 也是。还有别排太早的行程")
                MemoryWrittenView(items: [
                    MemoryNotice(id: "a", op: "add", text: "不吃牛肉", feature: "diet.avoid", dimension: "diet", lifetime: "long", source: "stated"),
                    MemoryNotice(id: "b", op: "add", text: "不吃牛肉", feature: "diet.avoid", dimension: "diet", lifetime: "long", source: "stated", subject: "Alice"),
                    MemoryNotice(id: "c", op: "add", text: "这次行程不要排太早", feature: "travel.pace", dimension: "travel", lifetime: "trip", source: "stated"),
                    MemoryNotice(id: "d", op: "delete", text: "不吃香菜", feature: "diet.avoid", dimension: "diet"),
                    MemoryNotice(id: "e", op: "add", text: "喜欢安静的地方", feature: "travel.lodging", dimension: "travel", source: "inferred", observations: 1),
                ], onManage: {})
                MemoryUsedView(items: [
                    MemoryNotice(id: "f", op: "use", text: "很能吃辣", feature: "diet.taste", dimension: "diet", resident: false),
                    MemoryNotice(id: "g", op: "use", text: "不吃香菜", feature: "diet.avoid", dimension: "diet", resident: true),
                ])
            }
            .listRowBackground(Color.clear)
        case .mapPreview:
            if let single = f.mapPins.first(where: { $0.expenses.count == 1 }) {
                Section("单笔") {
                    MapPreviewCard(pin: single, settlementCurrency: f.ledger.settlementCurrency, rates: f.rates, onSelectExpense: { _ in })
                        .listRowInsets(EdgeInsets(top: Spacing.s, leading: 0, bottom: 0, trailing: 0))
                        .listRowBackground(Color.clear)
                }
            }
            if let multi = f.mapPins.first(where: { $0.expenses.count > 1 }) {
                Section("多笔") {
                    MapPreviewCard(pin: multi, settlementCurrency: f.ledger.settlementCurrency, rates: f.rates, onSelectExpense: { _ in })
                        .listRowInsets(EdgeInsets(top: Spacing.s, leading: 0, bottom: 0, trailing: 0))
                        .listRowBackground(Color.clear)
                }
            }
        }
    }
}

struct DebugFixtures {
    var ledger: Ledger
    var me: EntityID?
    var settlement: Settlement
    var rows: [LedgerRow]
    var names: [String]
    var mapPins: [LedgerPersistence.MapPin]
    var rates: [String: Decimal]

    static func load(store: LedgerStore) -> DebugFixtures? {
        try? store.writer.read { db in
            guard let ledger = try Ledger.filter(Column("deletedAt") == nil).order(Column("createdAt")).fetchOne(db) else { return nil }
            let me = try Member.filter(Column("ledgerId") == ledger.id.description && Column("actorId") == store.actorId.description).fetchOne(db)?.participantId
            let activity = try LedgerStore.fetchLedgerRows(db, ledgerId: ledger.id)
            let picks = [
                activity.first { $0.consumerCount > 2 },
                activity.first { $0.consumerCount == 1 },
                activity.first { $0.currency != ledger.defaultCurrency },
            ].compactMap { $0 }
            let names = try Participant.filter(Column("ledgerId") == ledger.id.description).order(Column("createdAt")).fetchAll(db).map(\.name)
            let mapPins = try LedgerStore.fetchMapPins(db, ledgerId: ledger.id)
            let rates = Dictionary(uniqueKeysWithValues: try LedgerStore.fetchRates(db, ledgerId: ledger.id).map { ($0.currency, $0.rate) })
            return DebugFixtures(
                ledger: ledger, me: me, settlement: try LedgerStore.fetchSettlement(db, ledgerId: ledger.id), rows: picks, names: names,
                mapPins: mapPins, rates: rates
            )
        }
    }

    struct ProposalSample: Sendable {
        var title: String
        var state: ProposalState
        var payload: @Sendable (DebugFixtures) -> String
    }

    static let proposals: [ProposalSample] = [
        ProposalSample(title: "待确认 · 全员均分", state: .pending) { f in
            #"{"merchant":"焼肉 弘","amount":"12000","currency":"JPY","payer":"\#(f.names.last ?? "")","category":"餐饮","note":"含饮料"}"#
        },
        ProposalSample(title: "待确认 · 个人消费 · 结算币种", state: .pending) { f in
            #"{"merchant":"Lawson","amount":"12.50","currency":"CNY","payer":"\#(f.names.first ?? "")","consumers":["\#(f.names.first ?? "")"]}"#
        },
        ProposalSample(title: "已记账", state: .accepted) { f in
            #"{"merchant":"新干线","amount":"49960","currency":"JPY","payer":"\#(f.names.first ?? "")","category":"交通"}"#
        },
        ProposalSample(title: "已取消", state: .dismissed) { f in
            #"{"merchant":"便利店","amount":"338","currency":"JPY","payer":"\#(f.names.first ?? "")"}"#
        },
        ProposalSample(title: "解析失败 · 未知成员", state: .pending) { _ in
            #"{"merchant":"x","amount":"100","currency":"JPY","payer":"ghost"}"#
        },
        ProposalSample(title: "解析失败 · 金额精度", state: .pending) { f in
            #"{"merchant":"x","amount":"12.5","currency":"JPY","payer":"\#(f.names.first ?? "")"}"#
        },
    ]
}

extension Settlement {
    func with(_ change: (inout Settlement) -> Void) -> Settlement {
        var copy = self
        change(&copy)
        return copy
    }
}

extension LedgerRow {
    func with(_ change: (inout LedgerRow) -> Void) -> LedgerRow {
        var copy = self
        change(&copy)
        return copy
    }
}
#endif
