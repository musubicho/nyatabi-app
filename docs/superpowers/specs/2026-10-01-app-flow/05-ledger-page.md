# 05 账本页：出发前的行程页与按月看的账本

日期：2026-10-01。状态：待评审。
上游：[总 spec](../2026-10-01-app-flow-design.md)（第 3、4、6 节）、[阶段 1a：Plan 与 Journey](../2026-09-30-journey-plan-design.md)、[第 1 批行程](../2026-09-30-trip-home-and-plan-cards-design.md) §3.2（四格进度）。
视觉稿：Design 画布「Musubicho 新用户流程」（https://claude.ai/artifact/XVwJWRKdVcUKJXJmzJkvFb）。「现状与提议」页：④ 建好之后、D 建好后的行程页；「目标流程」页：① 第 4 步、② 出发前准备、⑦ 日常和旅行怎么共处 第 1 步。
依赖：[04 新旅行、新账本与转换](04-create-forms.md)（账本页拿到最新的日期，见 §3.1）。

## 1. 目标

- 旅行建好后，账本页先告诉你还要准备什么，不再是一排排空白天和 ¥0。
- 账本（日常、合租、家庭）按月看：头部是这个月花了多少，流水只列这个月。

## 2. 已确认决策（本 spec 新增）

| 问题 | 决策 |
|---|---|
| 出发前的头部 | 旅行阶段是「出发前」时，头部的分账 / 累计消费换成四格准备进度，与首屏大卡片同一个组件；旅行开始后（进行中、已结束）换回分账 / 累计消费。 |
| 「下一步」清单 | 只在出发前显示，三项：订住宿、想去哪、叫上同行的人。每项按 §4.2 的规则自动消失；用户也可以长按「不需要」把某一项在本机隐藏。三项都不显示时整节不显示。 |
| 想去哪 | AI 可用时打开这趟旅行的对话并填好问题；AI 不可用时直接打开新建想去的表单。登录 sheet 不在这里弹（由 03 管输入框发送时的情况）。 |
| 空白天 | 连续 2 天及以上的空白天收成一行，点开展开，展开状态只在本次页面内保留。 |
| 账本按月看 | 没有日期的账本，头部右侧从「累计消费」换成所选月份的合计；流水只列所选月份。默认是本月。 |
| 筛选与月份 | 筛选生效时不受月份限制，搜索和筛选照旧跨全部时间（现有行为）；清除筛选后回到所选月份。 |
| 一个人的账本 | 只有一个成员时不显示「分账」，月份合计占满整行。 |
| 改名 | 账本页「…」菜单的「共享账本」和该页标题改为「邀请」。 |

## 3. 现状

### 3.1 头部卡片

- `LedgerHeaderCard`（`App/Sources/Screen/Ledger/LedgerHeaderCard.swift:19-66`）对所有账本都显示「分账」和「累计消费」两格（`:31-35`）。出发前的旅行没有任何消费，所以是「记一笔后自动计算」（`:139`）和 `CN¥0.00`。
- 头部用的是 `LedgerViewController.ledger`（`LedgerViewController.swift:35, 100-110`），这是打开页面时的快照，改日期后不刷新。Journey 用的是观察得到的 `tripLedger`（`LedgerViewController+Journey.swift:16`）。04 负责让头部改用 `tripLedger`；本 spec 的阶段判断都基于 `tripLedger`。
- 头部的旅行进度用 `TripDay.progress(…, calendar: .current)`（`LedgerHeaderCard.swift:68`，`TripDay.swift:18`），按手机时区；首屏用 `TripStage`（`TripHome.swift:8-15`），按旅行时区。两处会在跨时区时差一天。
- 首屏出发前大卡片已有四格进度：`LedgerHeroView.checklist`（`App/Sources/Screen/Home/LedgerHeroView.swift:88-99`）读 `TripProgress`（`TripHome.swift:59-84`），但它是 `private`，账本页用不到。

### 3.2 Journey

- `Journey`（`Packages/LedgerKit/Sources/LedgerPersistence/Journey.swift:23-63`）为旅行的每一天都生成一个 `Day`；没有安排的天在 `appendJourney` 里补一条 `.emptyDay`（`LedgerViewController+Journey.swift:39-40`），显示「还没安排 · 添加行程」（`JourneyCells.swift:172-182`）。5 天的旅行建好后就是 5 张一样的空卡片。
- 想去一节始终在最后（`LedgerViewController+Journey.swift:43-44`）。
- 出发前也能记一笔和拍小票：头部有「记一笔」（`LedgerHeaderCard.swift:52`），底部输入框的附件菜单有拍照（`LedgerViewController.swift:344-348`）。这一点不用改，只在 §4.1 保持「记一笔」。

### 3.3 无日期账本

- 流水按天分组，覆盖全部时间（`LedgerViewController.swift:533-537`）。
- 「累计消费」来自 `observeStats(ledgerId:)`（`LedgerViewController.swift:487-492`，`StatsStore.swift:113`），是全部时间的合计。`fetchStats` 已经支持 `in range: Range<Date>?`（`StatsStore.swift:49-56`），只是没有人传。
- 统计页 `LedgerStatsViewController(ledgerId:)` 也只看全部时间（`LedgerStatsView.swift:169-180`）。

### 3.4 邀请

菜单项「共享账本」（`LedgerViewController.swift:85`）、页面标题「共享账本」（`ShareLedgerView.swift:129`）。还没认领的成员可由 `store.unclaimedParticipants(ledgerId:)` 查到（`SyncState.swift:103-112`），其他人的认领记录在 `member` 表（`Entities.swift:93`）。

## 4. 设计

### 4.1 头部卡片

`LedgerHeaderCard` 改为读 `tripLedger`，并按下面三种情况显示中间一行：

| 账本 | 中间一行 | 其余 |
|---|---|---|
| 旅行 · 出发前（`TripStage.upcoming`） | 四格进度 `TripProgressGrid`（框架 / 想去 / 机票 · 酒店 / 每天安排） | 标题上方 caption 改为「出发前 · 还有 N 天」；不显示 `KnotCord` |
| 旅行 · 进行中 / 已结束 | 现在的分账 + 累计消费 | 不变 |
| 账本（无日期） | 分账 + 月份合计（§4.4）；只有一个成员时只有月份合计 | 不显示 caption |

- 把 `LedgerHeroView.checklist` 和 `status` 提成 `App/Sources/Shared/TripProgressGrid.swift`，首屏和账本页共用，计数仍来自 `TripProgress(plans:startsOn:endsOn:)`。
- 阶段一律用 `TripStage(ledger: tripLedger, now:)`；caption 里「第 N 日」也改从 `TripStage.inProgress(day:count:)` 取，去掉对 `TripDay.progress(calendar: .current)` 的依赖。`KnotCord` 仍需要 `TripDay`，由 `TripStage` 的 `day/count` 构造。
- 「地图」「记一笔」两个 chip 在所有阶段都保留。

### 4.2 「下一步」清单

位置：头部卡片和筛选条之下、第一天之前，作为 `summary` 段里的一组行（`LedgerViewController.swift:527-529` 的 `.summary`），只在 `TripStage.upcoming`、没有筛选、不是只读时出现。

纯逻辑放 `LedgerDomain/TripChecklist.swift`：

```swift
public enum TripChecklistItem: String, Hashable, Sendable { case lodging, ideas, invite }

public struct TripChecklist: Hashable, Sendable {
    public var items: [TripChecklistItem]
    public var unbookedLodging: [Plan]      // 按 startDate 排序
    public var unclaimedNames: [String]
    public init(ledger: Ledger, plans: [Plan], unclaimed: [Participant], othersJoined: Bool, dismissed: Set<TripChecklistItem>, now: Date)
}
```

规则（plan 一律先去掉 `deletedAt != nil` 和 `canceledAt != nil`）：

| 项 | 出现条件 | 行的文案 | 点按 |
|---|---|---|---|
| 订住宿 | 有未订的住宿（`kind == .lodging && placeId == nil && confirmation == nil`，与 `TripProgress` 同口径）；或者旅行至少 1 晚且一条住宿 plan 都没有 | 主：订住宿；副：未订的标题和晚数，如「那霸住宿 3 晚、本部住宿 1 晚还没订」，没有住宿 plan 时为「还没加住宿」 | 有未订的：打开最早一条（`openPlan`）；没有住宿 plan：`addPlan(on: startsOn)` |
| 想去哪 | 想去（`startDate == nil`）为 0 条 | 主：想去哪；副：AI 可用时「问 AI，或自己加」，不可用时「加几个想去的地方」 | AI 可用：打开这趟的对话，输入框填好「\(名称)还有哪些值得去？」并聚焦，不自动发送；不可用：`addPlan(on: nil)` |
| 叫上同行的人 | 有未认领的成员，且还没有别人加入（`member` 表里没有 actorId 不是本机的记录） | 主：叫上同行的人；副：「阿树、小林还没加入」（最多列 3 个，超出写「等 N 人」） | 推 `ShareLedgerViewController` |

- 行样式：32pt 图标 tile（`Color.accentColor` 16%，符号 `bed.double`、`mappin.and.ellipse`、`person.badge.plus`），主标题 `.body.weight(.medium)`，副标题 `.footnote` `.secondary`，右侧 disclosure。节标题「下一步」。
- 长按菜单「不需要」：把该项写入 `UserDefaults` 键 `checklistDismissed.<ledgerId>`（字符串数组），本机不再显示这一项。没有撤回入口：清单是提示，不是任务。
- 「AI 可用」读 `AISource.unavailableReason == nil`（与 `LedgerViewController.swift:368` 同一判断）。
- 想去哪的对话：`openChat()` 返回的 `ChatViewController` 上设置 `composer.text` 并让输入框成为第一响应者（参照 `ChatViewController+LedgerCards.swift:46` 的「改一下：」）。
- 数据来源：plans 已在 `observeJourney`；未认领成员和「别人已加入」在同一个 `ValueObservation` 里读 `participant` 与 `member`（`ledgerId`、`deletedAt IS NULL`），本机 actorId 用 `store.actorId`。

### 4.3 空白天折叠

「空白天」= 旅行内的一天（`tripDay != nil`），白天没有任何项：items 只有 `.night` 或为空。这就是现在补 `.emptyDay` 的条件（`LedgerViewController+Journey.swift:39-40`）。

纯逻辑加在 `Journey`：

```swift
public enum Segment: Hashable, Sendable {
    case day(Day)
    case blank([Day])   // 至少 2 天
}
public func segments(expanded: Set<String>, keepOpen: String?) -> [Segment]
```

- 连续 ≥ 2 个空白天组成一段 `.blank`；`expanded` 里有这段第一天日期的，拆回逐天 `.day`。
- `keepOpen` 是旅行时区里的今天：今天所在的空白天不并入任何一段（它前后各自成段），让旅行中的「今天」始终单独可见。
- 折叠行文案：「11/2 – 11/4 · 3 天还没安排」；段内有住宿夜时副标题「住在 那霸住宿」（去重后的 plan 标题，用「、」连接）。点按展开。整趟都空白时也只是一行。
- 折叠行用新的 section `journeyBlank(String)`（第一天日期）和 item `blankRun(String)`；展开状态存在 `LedgerViewController` 的 `expandedBlankRuns: Set<String>`，不持久化。
- `positionJourneyOnce`（`LedgerViewController+Journey.swift:120-132`）找目标日期时，目标落在折叠段里就滚到这一段。
- 天头的「+」和段内展开后的「添加行程」行为不变。

### 4.4 账本按月看

适用于没有日期的账本（`ledger.startsOn == nil`）。旅行账本不变。

纯逻辑放 `LedgerPersistence/LedgerMonth.swift`：

```swift
public struct LedgerMonth: Hashable, Comparable, Sendable {
    public var year: Int, month: Int
    public init(_ date: Date, in zone: TimeZone)
    public func range(in zone: TimeZone) -> Range<Date>
    public func adding(_ months: Int) -> LedgerMonth
    public func elapsedDays(now: Date, in zone: TimeZone) -> Int   // 本月到今天；过去的月份是整月天数；未来为 0
    public static func span(_ rows: [LedgerRow], now: Date, in zone: TimeZone) -> ClosedRange<LedgerMonth>  // 最早一笔所在月 … max(本月, 最晚一笔所在月)
}
```

- 时区：`TripHome.zone(of: tripLedger)`（`ledger.timeZone`，为空用手机时区）。一笔消费属于哪个月按 `range.contains(row.occurredAt)` 判断，与合计用的区间一致。
- 头部右格：标题行是月份切换「‹ 10月 ›」（不是本年时显示「2025年10月」），左右按钮到 `span` 两端时禁用；数值是 `fetchStats(db, ledgerId:, in: month.range)` 的分类合计（与现在「累计消费」同一算法，含缺汇率提示）；脚注「N 笔 · 日均 ¥X」，N 只数 `kind == .expense`，日均 = 合计 ÷ `elapsedDays`（为 0 时不显示日均）。点数值区域仍进统计页，统计页带上同一个月份区间（`LedgerStatsViewController(ledgerId:range:)`，`observeStats` 增加 `range` 参数透传给 `fetchStats`），标题「统计 · 10月」。
- 流水：没有筛选时，`applySnapshot` 只放所选月份的行（按天分组不变）；所选月份没有消费时显示空状态「这个月还没有消费」，描述同现在（`LedgerViewController.swift:428`）。整本账本没有任何消费时仍是现在的空状态。
- 筛选生效时：不按月份过滤，`FilterResultView` 照旧；头部仍显示所选月份。日期筛选的候选天（`ExpenseFilterBar.Options.days`，`LedgerViewController.swift:519`）不变。
- 月份切换存在 `LedgerViewController` 的 `selectedMonth`，默认本月，不持久化；切到别的月份后回到前台不重置。
- 观察：`observeStats` 换成按 `selectedMonth` 重新订阅（切换月份时取消旧的 observation 再建新的）。旅行账本仍用不带区间的版本。

### 4.5 邀请

- `LedgerViewController.swift:85` 菜单项改为「邀请」，图标 `person.badge.plus`。
- `ShareLedgerView.swift:129` 标题改为「邀请」。页面内「退出共享」不改（那是离开，不是邀请）。

## 5. 文案

| 位置 | 文案 |
|---|---|
| 出发前 caption | 出发前 · 还有 N 天（N = 1 时「明天出发」） |
| 清单节标题 | 下一步 |
| 订住宿 | 订住宿 / 那霸住宿 3 晚、本部住宿 1 晚还没订 / 还没加住宿 |
| 想去哪 | 想去哪 / 问 AI，或自己加 / 加几个想去的地方 |
| 想去哪预填 | \(旅行名称)还有哪些值得去？ |
| 叫上同行的人 | 叫上同行的人 / 阿树、小林还没加入 / 阿树、小林、小雨等 5 人还没加入 |
| 长按 | 不需要 |
| 折叠行 | 11/2 – 11/4 · 3 天还没安排 / 住在 那霸住宿 |
| 月份 | ‹ 10月 › / 2025年10月 |
| 月份脚注 | 42 笔 · 日均 ¥43 |
| 月份空状态 | 这个月还没有消费 |
| 菜单、页标题 | 邀请 |

## 6. 测试

LedgerDomain（`Packages/LedgerKit/Tests/LedgerDomainTests/TripChecklistTests.swift`）：

- 有未订住宿 → 出现订住宿，`unbookedLodging` 按日期排序；订好（有 placeId 或 confirmation）或取消后消失。
- 旅行 ≥ 1 晚且没有住宿 plan → 出现「还没加住宿」；当天往返（0 晚）不出现。
- 想去为 0 → 出现；有 1 条想去后消失；已取消的想去不算。
- 有未认领成员 → 出现叫人；所有人已认领或有别人加入后消失；只有自己一人时不出现。
- `dismissed` 里的项不出现。

LedgerPersistence：

- `JourneyTests` 增加 `segments`：5 天全空 → 一段；第 3 天有安排 → 两段（1–2、4–5）；只有 1 个空白天 → 不折叠；只有住宿夜的天算空白；`expanded` 拆开指定段；`keepOpen` 落在段中间时拆成前后两段且今天单独。
- `LedgerMonthTests`：跨年 `adding`；`range` 在 `Asia/Tokyo` 与 `Asia/Shanghai` 的边界；`elapsedDays` 本月 / 过去 / 未来；`span` 无消费时是本月单月、有未来消费时延伸到那个月。
- `StatsStore` 已有区间参数，补一条：两个月的消费，按月区间只合计当月，缺汇率仍列出。

UI（模拟器手测，记录在 PR 描述里）：

- 新建一趟 5 天、两段住宿的旅行：头部是四格进度，下一步三项都在，5 天收成一行；点开展开；返回再进入时重新折叠。
- 加一条想去 → 想去哪消失；订住宿表单里填预订号 → 订住宿副标题少一段，全部订好后消失。
- 日常账本：头部是本月合计；切到上个月流水和合计都变；搜索商户能搜到上个月的；清除后回到所选月份。
- 菜单与页标题是「邀请」。

## 7. 实现顺序

1. `TripProgressGrid` 抽出，首屏改用它（无行为变化）。
2. 头部卡片按阶段切换（依赖 04 让头部读 `tripLedger`）。
3. `Journey.segments` + 折叠行。
4. `TripChecklist` + 下一步清单。
5. `LedgerMonth` + 按月头部与流水 + 统计页带区间。
6. 「邀请」改名。

## 8. 不做

- 清单的「不需要」撤回入口、跨设备同步。
- 机票 / 交通的待订提醒（四格进度里已计入「机票 · 酒店」，清单只管住宿）。
- 月份的环比、预算、按周看（总 spec §5「日常的范围」）。
- 旅行账本按月看。

## 9. 待定

- 无。与总 spec 无冲突。注：总 spec §7 把「改日期后页面刷新」划给 04，本 spec 的头部阶段切换依赖它；如果 04 晚于 05 实现，05 第 2 步需要先顺手把 `headerCard` 的 `ledger` 换成 `tripLedger`。
