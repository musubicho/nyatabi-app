import LedgerDomain
import UIKit

// Every home-hero layout, with made-up rows so it does not depend on the simulator database.
final class DebugHeroGalleryViewController: UIViewController {
    private let appearance = UISegmentedControl(items: ["Light", "Auto", "Dark"])
    private let scroll = UIScrollView()
    private let column = UIStackView()

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "首页卡片"
        view.backgroundColor = .pageBackground
        view.accessibilityIdentifier = "gallery-hero-screen"
        appearance.selectedSegmentIndex = 1
        appearance.accessibilityIdentifier = "hero-gallery-appearance"
        appearance.addAction(UIAction { [weak self] _ in self?.applyAppearance() }, for: .valueChanged)
        appearance.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        column.axis = .vertical
        column.spacing = Spacing.xl
        column.isLayoutMarginsRelativeArrangement = true
        column.layoutMargins = UIEdgeInsets(top: Spacing.l, left: Spacing.l, bottom: Spacing.xl, right: Spacing.l)
        column.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(appearance)
        view.addSubview(scroll)
        scroll.addSubview(column)
        for sample in Self.samples {
            column.addArrangedSubview(block(sample))
        }
        NSLayoutConstraint.activate([
            appearance.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Spacing.s),
            appearance.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Spacing.l),
            appearance.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Spacing.l),
            scroll.topAnchor.constraint(equalTo: appearance.bottomAnchor, constant: Spacing.s),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            column.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            column.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            column.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            column.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
        ])
    }

    private func applyAppearance() {
        overrideUserInterfaceStyle = switch appearance.selectedSegmentIndex {
        case 0: .light
        case 2: .dark
        default: .unspecified
        }
    }

    private func block(_ sample: Sample) -> UIView {
        let title = UILabel()
        title.font = .appPreferredFont(forTextStyle: .footnote)
        title.textColor = .secondaryLabel
        title.numberOfLines = 0
        title.text = sample.title
        title.accessibilityIdentifier = sample.id
        let stack = UIStackView(arrangedSubviews: [title, FittingHost(HomeHeroView(sample.configuration))])
        stack.axis = .vertical
        stack.spacing = Spacing.s
        stack.accessibilityIdentifier = sample.id
        return stack
    }

    private struct Sample {
        var id: String
        var title: String
        var configuration: HomeHeroView.Configuration
    }

    private static let samples: [Sample] = [
        daily("hero-daily-empty", "日常 · 空账本，按钮靠右", month: 0),
        daily("hero-daily-year", "日常 · 本月没花，第二格是今年", month: 0, year: 3450),
        daily("hero-daily-shares", "日常 · 分类条、今日明细、别人欠我", month: 900, net: 128, shares: true, today: true),
        daily("hero-daily-owe", "日常 · 我欠，没有今日明细", month: 420, net: -86, shares: true),
        daily("hero-daily-readonly", "日常 · 只读，没有按钮", month: 0, readOnly: true),
        daily("hero-daily-long", "日常 · 名字两行，封面让开", month: 12880, shares: true, name: "京都四条河原町 ごちそう焼むすび 五日特别限定套餐账本"),

        upcoming("hero-upcoming-open", "出发前 · 未订，记一笔和拍小票在左，打开旅行在右", unbooked: true),
        upcoming("hero-upcoming-booked", "出发前 · 机票酒店都订了", unbooked: false),
        upcoming("hero-upcoming-readonly", "出发前 · 只读，只剩打开旅行", unbooked: true, readOnly: true),
        upcoming("hero-upcoming-long", "出发前 · 长名字", unbooked: false, name: "冲绳海边五日 家庭旅行 含离岛船票和浮潜"),

        live("hero-live-mid", "进行中 · 第 3/5 天，结绳、下一站、头像、今日有账、我欠", day: 3, count: 5, next: true, place: true, faces: 3, today: 86, todayCount: 2, net: -40),
        live("hero-live-first", "进行中 · 第 1 天", day: 1, count: 10, next: true, place: true, faces: 1),
        live("hero-live-last", "进行中 · 最后一天", day: 5, count: 5, faces: 2, today: 220, todayCount: 4, net: 60),
        live("hero-live-long", "进行中 · 20 天，结绳不打每天的结", day: 8, count: 20, next: true, place: false, faces: 4),
        live("hero-live-one", "进行中 · 只有 1 天", day: 1, count: 1, faces: 2, today: 35, todayCount: 1),
        live("hero-live-recent", "进行中 · 没有行程日", day: nil, count: 5, faces: 2, today: 0, todayCount: 0, net: 0),
        live("hero-live-cord-before", "进行中 · 进度线还没开始", day: 0, count: 6),
        live("hero-live-cord-after", "进行中 · 进度线已经走完", day: 7, count: 6),
        live("hero-live-owed", "进行中 · 今天没花钱，别人欠我", day: 2, count: 4, faces: 2, today: 0, todayCount: 0, net: 240),
        live("hero-live-rate", "进行中 · 缺汇率", day: 2, count: 4, tone: .warning, status: "Exchange rate missing"),
        live("hero-live-settled", "进行中 · 余额已结清", day: 2, count: 4, net: 0, tone: .neutral, status: "Settled up"),
        live("hero-live-chat", "进行中 · 群聊 3 条未读", day: 3, count: 5, next: true, place: true, faces: 3, unread: 3),
        live("hero-live-chat-many", "进行中 · 群聊 99+ 未读", day: 2, count: 4, faces: 4, unread: 128),
        live("hero-live-readonly", "进行中 · 只读，五个头像，没有按钮", day: 3, count: 5, faces: 6, today: 18, todayCount: 1, readOnly: true),

        back("hero-back-done", "回来了 · 已结清，标记完成", net: 0),
        back("hero-back-owe", "回来了 · 我欠，去结算", net: -320),
        back("hero-back-owed", "回来了 · 别人欠我，还有小票", net: 860, receipts: 2),
        back("hero-back-rate", "回来了 · 缺汇率，还有小票", net: -120, tone: .warning, status: "Exchange rate missing", receipts: 1),
        back("hero-back-readonly", "回来了 · 只读", net: 0, readOnly: true, receipts: 3),
    ]

    private static func daily(_ id: String, _ title: String, month: Int, year: Int = 0, net: Int? = nil, shares: Bool = false, today: Bool = false, readOnly: Bool = false, name: String = "Singapore business trip") -> Sample {
        let ledger = book(name: name, cover: "suitcase")
        let amount = cny(month)
        let balance = (net ?? 0) == 0 ? nil : Money(minor: Int64(net ?? 0) * 100, currency: "CNY")
        var row = HomeRow(
            ledger: ledger, members: 1, total: amount, status: "", tone: (net ?? 0) > 0 ? .receive : (net ?? 0) < 0 ? .owe : .neutral,
            net: balance, today: today ? cny(41) : cny(0),
            todayCount: today ? 2 : 0, expenseCount: month > 0 ? 6 : 0, isReadOnly: readOnly,
            month: amount, monthShares: shares ? shareBar(month) : [], todayItems: today ? spends : [])
        row.year = cny(year)
        return Sample(id: id, title: title, configuration: hero(row))
    }

    private static func upcoming(_ id: String, _ title: String, unbooked: Bool, readOnly: Bool = false, name: String = "日本旅行") -> Sample {
        let ledger = book(name: name, cover: name.contains("冲绳") ? "island" : "fuji", start: "2026-10-06", end: "2026-10-10")
        let plans = tripPlans(ledger.id, start: "2026-10-06", end: "2026-10-10", unbooked: unbooked)
        let row = HomeRow(
            ledger: ledger, members: 4, total: cny(0), status: "", tone: .neutral, net: nil, today: cny(0),
            expenseCount: 0, isReadOnly: readOnly, plans: plans, month: cny(0))
        return Sample(id: id, title: title, configuration: hero(row, stage: .upcoming(daysLeft: 3)))
    }

    private static func live(_ id: String, _ title: String, day: Int?, count: Int, next: Bool = false, place: Bool = false, faces faceCount: Int = 0, today: Int = 0, todayCount: Int = 0, net: Int? = nil, tone: HomeRow.Tone = .neutral, status: String = "", readOnly: Bool = false, unread: Int64 = 0) -> Sample {
        let start = "2026-10-01"
        let end = endDay(start, count: count)
        let ledger = book(name: "京都五日", cover: "fuji", settlement: "JPY", start: start, end: end)
        let upcoming = next ? plan(ledger.id, .meal, "锦市场午饭", date: start, time: "12:30", place: place) : nil
        let resolvedTone: HomeRow.Tone = tone != .neutral ? tone : (net ?? 0) > 0 ? .receive : (net ?? 0) < 0 ? .owe : .neutral
        let row = HomeRow(
            ledger: ledger, members: max(faceCount, 2), total: cny(2543), status: status, tone: resolvedTone,
            net: net.map { Money(minor: Int64($0) * 100, currency: "CNY") }, today: cny(today), todayCount: todayCount,
            faces: Array(people.prefix(faceCount)), expenseCount: 12, isReadOnly: readOnly, plans: upcoming.map { [$0] } ?? [],
            month: cny(0), todayItems: todayCount > 0 ? spends : [])
        var configuration = hero(row, day: day.map { TripDay(index: $0, count: count) }, stage: .inProgress(day: max(day ?? 1, 1), count: count), next: upcoming)
        configuration.unread = unread
        return Sample(id: id, title: title, configuration: configuration)
    }

    private static func back(_ id: String, _ title: String, net: Int = 0, tone: HomeRow.Tone = .neutral, status: String = "", readOnly: Bool = false, receipts: Int = 0) -> Sample {
        let ledger = book(name: "冲绳 2026.08", cover: "island", start: "2026-08-10", end: "2026-08-13")
        let resolved: HomeRow.Tone = tone != .neutral ? tone : net > 0 ? .receive : net < 0 ? .owe : .neutral
        let balance = cny(abs(net)).formatted
        let said = !status.isEmpty ? String(localized: String.LocalizationValue(status)) : net > 0 ? String(localized: "You're owed \(balance)") : net < 0 ? String(localized: "You owe \(balance)") : String(localized: "Settled up")
        var row = HomeRow(
            ledger: ledger, members: 3, total: cny(811), status: said, tone: resolved,
            net: Money(minor: Int64(net) * 100, currency: "CNY"), today: cny(0), expenseCount: 9,
            isReadOnly: readOnly, openItems: receipts, month: cny(0))
        row.myShare = cny(270)
        return Sample(id: id, title: title, configuration: hero(row, stage: .finished, returned: true))
    }

    private static func hero(_ row: HomeRow, day: TripDay? = nil, stage: TripStage? = nil, returned: Bool = false, next: Plan? = nil) -> HomeHeroView.Configuration {
        HomeHeroView.Configuration(
            row: row, day: day, stage: stage, returned: returned, next: next,
            onScan: { _ in }, onWrite: {}, onOpen: {}, onSettle: {}, onFinish: {}, directions: { _ in nil })
    }

    private static func book(name: String, cover: String, currency: String = "CNY", settlement: String = "CNY", start: String? = nil, end: String? = nil) -> Ledger {
        let actor = EntityID(rawValue: 1)
        return Ledger(
            id: EntityID(), name: name, type: cover, defaultCurrency: currency, settlementCurrency: settlement,
            createdAt: .now, updatedAt: .now, startsOn: start, endsOn: end, timeZone: "Asia/Tokyo",
            version: 1, createdBy: actor, updatedBy: actor)
    }

    private static func plan(_ ledger: EntityID, _ kind: PlanKind, _ title: String, date: String?, time: String? = nil, place: Bool = false, confirmation: String? = nil) -> Plan {
        let id = EntityID()
        let draft = PlanDraft(
            ledgerId: ledger, kind: kind, title: title, placeId: place ? EntityID() : nil,
            startDate: date, startTime: time, confirmation: confirmation)
        return Plan(id: id, draft: draft, createdAt: .now, updatedAt: .now, version: 1, createdBy: id, updatedBy: id)
    }

    private static func tripPlans(_ ledger: EntityID, start: String, end: String, unbooked: Bool) -> [Plan] {
        [
            plan(ledger, .flight, "去程航班", date: start, time: "09:20", confirmation: unbooked ? nil : "NH 123"),
            plan(ledger, .lodging, "町家", date: start, place: !unbooked, confirmation: unbooked ? nil : "已确认"),
            plan(ledger, .sight, "清水寺", date: nil),
            plan(ledger, .meal, "先斗町晚饭", date: start, time: "18:30"),
            plan(ledger, .sight, "伏见稻荷", date: "2026-10-07", time: "10:00"),
            plan(ledger, .meal, "岚山午餐", date: end, time: "12:00"),
        ]
    }

    private static func endDay(_ start: String, count: Int) -> String {
        let parts = start.split(separator: "-").compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .current
        let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) ?? .now
        let end = calendar.date(byAdding: .day, value: max(count - 1, 0), to: date) ?? date
        let bits = calendar.dateComponents([.year, .month, .day], from: end)
        return String(format: "%04d-%02d-%02d", bits.year ?? 2026, bits.month ?? 1, bits.day ?? 1)
    }

    private static func shareBar(_ month: Int) -> [HomeRow.Share] {
        let food = month / 2
        let transit = month / 5
        let lodging = month / 4
        let rest = max(month - food - transit - lodging, 0)
        return [
            HomeRow.Share(category: "food", amount: cny(food)),
            HomeRow.Share(category: "transit", amount: cny(transit)),
            HomeRow.Share(category: "lodging", amount: cny(lodging)),
            HomeRow.Share(category: CategoryPresets.other, amount: cny(rest), isRest: true),
        ].filter { $0.amount.minor > 0 }
    }

    private static func cny(_ major: Int) -> Money { Money(minor: Int64(major) * 100, currency: "CNY") }

    private static let spends = [
        HomeRow.Spend(merchant: "午饭", amount: cny(35)),
        HomeRow.Spend(merchant: "ごちそう焼むすび 京都四条河原町店", amount: cny(6)),
    ]

    private static let people: [HomeRow.Face] = [
        HomeRow.Face(name: "阿猫", avatar: "neko"),
        HomeRow.Face(name: "小林", avatar: "shiba"),
        HomeRow.Face(name: "百合", avatar: nil),
        HomeRow.Face(name: "熊猫", avatar: "panda"),
        HomeRow.Face(name: "小周", avatar: "usagi"),
        HomeRow.Face(name: "阿明", avatar: nil),
    ]
}

private final class FittingHost: UIView {
    private let content: UIView
    private var measuring = false
    private var lastWidth: CGFloat = 0

    init(_ content: UIView) {
        self.content = content
        super.init(frame: .zero)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize {
        guard !measuring else { return CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric) }
        let width = bounds.width > 1 ? bounds.width : 360
        measuring = true
        let size = content.systemLayoutSizeFitting(
            CGSize(width: width, height: 0),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel)
        measuring = false
        return CGSize(width: UIView.noIntrinsicMetric, height: size.height + 10)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard abs(bounds.width - lastWidth) > 0.5 else { return }
        lastWidth = bounds.width
        invalidateIntrinsicContentSize()
    }
}
