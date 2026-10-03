import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI

enum DebugGallery: String, CaseIterable, Identifiable {
    case balance = "gallery-balance"
    case expenseRow = "gallery-expense-row"
    case proposal = "gallery-proposal"
    case chat = "gallery-chat"
    case markdown = "gallery-markdown"
    case mapPreview = "gallery-map-preview"
    case hero = "gallery-hero"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .balance: "Balance Card"
        case .expenseRow: "Expense Row"
        case .proposal: "Expense Proposal Card"
        case .chat: "Chat Bubbles"
        case .markdown: "AI Message Markdown"
        case .mapPreview: "Map Preview Card"
        case .hero: "Home Hero Card"
        }
    }

    var symbol: String {
        switch self {
        case .balance: "yensign.circle"
        case .expenseRow: "list.bullet.rectangle"
        case .proposal: "square.and.pencil"
        case .chat: "bubble.left.and.bubble.right"
        case .markdown: "textformat"
        case .mapPreview: "map"
        case .hero: "house"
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
            ContentUnavailableView("No ledger data", systemImage: "tray", description: Text("Reset the sample data on the Debug page first."))
        }
    }

    @ViewBuilder
    private func content(_ f: DebugFixtures) -> some View {
        switch gallery {
        case .balance:
            Section("Normal") { BalanceCardView(settlement: f.settlement, myParticipantId: f.me) }
            Section("Exchange rate missing") { BalanceCardView(settlement: f.settlement.with { $0.missingRates = ["USD", "HKD"] }, myParticipantId: f.me) }
            Section("You're owed") { BalanceCardView(settlement: f.settlement, myParticipantId: f.settlement.rows.max { $0.net.minor < $1.net.minor }?.participantId) }
            Section("Everyone's settled up") {
                BalanceCardView(settlement: f.settlement.with { s in s.rows = s.rows.map { row in var row = row; row.net.minor = 0; return row } }, myParticipantId: f.me)
            }
            Section("Empty ledger") { BalanceCardView(settlement: Settlement(currency: "CNY", rows: [], missingRates: []), myParticipantId: nil) }
        case .expenseRow:
            Section("Group / personal / foreign currency") {
                ForEach(f.rows, id: \.id) { ExpenseRowView(row: $0) }
            }
            if let first = f.rows.first {
                Section("Very long merchant name") {
                    ExpenseRowView(row: first.with { $0.merchant = "ごちそう焼むすび おにまる 京都四条河原町店 特別限定セット 期間限定" })
                }
                Section("Split among 0 people") {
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
            Section("User") {
                UserBubbleView(text: "晚饭 9700 日元，百合付的，四人分")
                UserBubbleView(text: "短")
            }
            Section("New trip card") {
                LedgerProposalCardView(state: .pending, proposal: try? JSONDecoder().decode(LedgerProposal.self, from: Data("""
                    {"name":"冲绳 5 日","members":["阿猫","小林"],"currency":"JPY","settlementCurrency":"CNY","startsOn":"2026-10-12","endsOn":"2026-10-16","cover":"beach"}
                    """.utf8)), onAccept: {}, onRevise: {}, onOpen: {})
            }
            Section("Assistant") {
                VStack(spacing: 4) {
                    AssistantBubbleView(text: "这周一共 **38,200 円**", isLast: false)
                    AssistantBubbleView(text: "大头是周二的温泉旅馆，占了一半多", isFirst: false, isLast: false)
                    AssistantBubbleView(text: "剩下主要是吃饭和电车", isFirst: false)
                }
                AssistantBubbleView(text: "按类别：\n- 住宿 24000\n- 餐饮 6400")
            }
            Section("Failed") {
                FailedMessageView(segments: [], error: "HTTP 401: invalid api key", onRetry: {})
                FailedMessageView(segments: ["已经输出的一部分内容……"], error: "已停止", onRetry: {})
                FailedMessageView(segments: [], error: "compactionInvalid", onRetry: {})
            }
            Section("Status") {
                AgentStatusView(status: .thinking)
                AgentStatusView(status: .compacting)
                AgentStatusView(status: .working("正在生成记账卡片…"))
                CompactionDividerView()
            }
            Section("Memories") {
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
        case .markdown:
            ForEach(DebugFixtures.markdownSamples, id: \.title) { sample in
                Section(sample.title) {
                    VStack(spacing: 4) {
                        let segments = Message.segments(sample.text)
                        ForEach(segments.indices, id: \.self) { index in
                            AssistantBubbleView(text: segments[index], isFirst: index == 0, isLast: index == segments.count - 1)
                        }
                    }
                    Text(sample.text)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .listRowBackground(Color.clear)
            }
        case .hero:
            EmptyView()
        case .mapPreview:
            if let single = f.mapPins.first(where: { $0.expenses.count == 1 }) {
                Section("Single expense") {
                    MapPreviewCard(pin: single, settlementCurrency: f.ledger.settlementCurrency, rates: f.rates, onSelectExpense: { _ in })
                        .listRowInsets(EdgeInsets(top: Spacing.s, leading: 0, bottom: 0, trailing: 0))
                        .listRowBackground(Color.clear)
                }
            }
            if let multi = f.mapPins.first(where: { $0.expenses.count > 1 }) {
                Section("Multiple expenses") {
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

    static let markdownSamples: [(title: String, text: String)] = [
        ("行内样式", "这周一共 **38,200 円**，*大头*是住宿，~~已删除~~，`JPY` 记在原币"),
        ("链接", "地址在 [Google Maps](https://maps.google.com/?q=Kyoto)，也可以直接打开 https://example.com/a/very/long/path/that/should/wrap/in/the/bubble"),
        ("列表合并成一个气泡", "按类别：<next/>- 住宿 24000<next/>- 餐饮 6400<next/>- 交通 7800"),
        ("有序列表", "1. 先确认金额\n2. 再选付款人\n3. 最后记账"),
        ("中文顿号列表", "1、早餐\n2、午餐\n3、晚餐"),
        ("空行分段", "第一句话。\n\n第二句话。\n\n第三句话。"),
        ("单个换行保留", "第一行\n第二行\n第三行"),
        ("标题", "# 行程\n## 第一天"),
        ("代码块", "```\nlet total = 38200\n```"),
        ("表格", "| 项目 | 金额 |\n| --- | ---: |\n| 住宿 | 24000 |\n| **餐饮** | 6400 |\n| 交通 | 7800 |"),
        ("宽表格", "| 日期 | 商户 | 付款人 | 金额 |\n| --- | --- | :---: | ---: |\n| 10/2 | 6673号小馆 | 我 | 88 |\n| 10/3 | ごちそう焼むすび おにまる 京都四条河原町店 | 百合 | 1,280 |"),
        ("引用", "> 不吃牛肉\n> 也别排太早"),
        ("引用 + 正文", "你之前说过：\n\n> 不吃牛肉\n\n所以这家烤肉先跳过"),
        ("嵌套列表", "1. 京都\n   - 清水寺\n   - 祇园\n2. 大阪"),
        ("分隔线", "上面\n\n---\n\n下面"),
        ("转义与符号", "价格 \\*不是\\* 斜体，5 * 3 = 15，_下划线_ 和 a_b_c"),
        ("混排英文", "The old **824 CNY** card is still there — just *dismiss* it."),
        ("未闭合标记", "**没闭合的粗体，和 `没闭合的代码"),
    ]

    static let proposals: [ProposalSample] = [
        ProposalSample(title: "待确认 · 全员均分", state: .pending) { f in
            #"{"merchant":"焼肉 弘","amount":"12000","currency":"JPY","payer":"\#(f.names.last ?? "")","category":"food","note":"含饮料"}"#
        },
        ProposalSample(title: "待确认 · 个人消费 · 结算币种", state: .pending) { f in
            #"{"merchant":"Lawson","amount":"12.50","currency":"CNY","payer":"\#(f.names.first ?? "")","consumers":["\#(f.names.first ?? "")"]}"#
        },
        ProposalSample(title: "已记账", state: .accepted) { f in
            #"{"merchant":"新干线","amount":"49960","currency":"JPY","payer":"\#(f.names.first ?? "")","category":"transit"}"#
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
