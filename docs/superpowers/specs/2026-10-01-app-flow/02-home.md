# 02 首屏

日期：2026-10-01。状态：待评审。
上游：[整体操作链路调整（总 spec）](../2026-10-01-app-flow-design.md) §6「首屏规则」；[第 1 批行程：新首屏](../2026-09-30-trip-home-and-plan-cards-design.md) §3（本 spec 取代其中 3.1、3.3、3.4 的规则部分）。
视觉稿：Design 画布「Musubicho 新用户流程」（https://claude.ai/artifact/XVwJWRKdVcUKJXJmzJkvFb）「目标流程」页的「① 起念」第 1 屏、「④ 旅行中」第 1 屏、「⑤ 回来后」第 1、3 屏、「⓪」第 2、4 屏、「⑦」第 2、3 屏；「现状与提议」页的「A 首屏空状态」「E 回到首屏」。

## 1. 目标

首屏只回答一件事：现在该看哪一本、在哪儿记下一笔。

- 大卡片按总 spec §6.1 选：旅行中 → 即将出发 → 刚回来还没结清 → 账本（本月）→ 空状态。
- 输入框默认发到大卡片那一本；菜单里能选到所有还在用的旅行和账本。
- 任何非空的大卡片都能「记一笔」「拍小票」。
- 空首屏只有一个起点：旅行；日常是一行次要入口。

## 2. 本子 spec 新增的决策

| 问题 | 决策 |
|---|---|
| 选择逻辑放哪 | `LedgerDomain/TripHome.swift`，纯函数加单测，App 只喂数据。 |
| 「回来后」的窗口 | 旅行时区里今天距 `endsOn` 1–14 天，且（我的余额 ≠ 0，或缺汇率，或有待处理的小票）。待处理的小票 = 同步数据里还没处理的小票，条件只写在 `ReceiptStore` 的一个共用查询里：本批是 `receipt.expenseId IS NULL`，07 加上 `AND receipt.planId IS NULL`（07 §4.5）。不数 AI 卡片：卡片按人私有、不同步，数它会让同一本账在不同成员、不同设备上结果不一样；带小票的卡片没处理时，小票本身已经被数到。 |
| 账本大卡片选哪本 | `lastOpenedLedger` 指向的无日期账本；没有或已不在时，取最近一笔消费 `createdAt` 最新的无日期账本；都没有消费时取最新建的。 |
| 大卡片包括只读账本 | 是（同现在）；只读时不显示「记一笔」「拍小票」。输入框目标只在可写账本里选。 |
| 「记一笔」 | 只打开记账表单（`ExpenseForm.present`）。长按菜单的「记一笔到这里」改成「记一笔」，行为同上；删除 `compose(in:)`。 |
| 出发前大卡片的按钮 | 「记一笔」「拍小票」「打开行程」三个；成员头像去掉（人数在副标题里）。 |
| 回来后「结清」 | 推入该账本页并直接弹出结清方式 sheet（`LedgerViewController` 新增 `opensSettlement` 参数）。我的余额为 0 时不显示「结清」，换成「标记为已完成」（走现有 `confirmArchive`）。 |
| 空状态的日常入口 | 「也记日常开销？加一本日常」直接建「日常」（同 01 §2），不打开表单。合租、家庭走「+ → 新账本」。 |
| 没有旅行时的出门入口 | 大卡片是账本、且没有进行中 / 即将出发的旅行时，大卡片下面加一行「要出门？」+「说说去哪」「自己填」。 |

## 3. 现状

- 选择：`TripHome.featured` 只认进行中和即将出发（`Packages/LedgerKit/Sources/LedgerDomain/TripHome.swift:28-35`）；`TripHome.target` 用同一规则做输入框默认（`:44-52`），没有命中就是「新旅行」。
- 首屏控制器：`App/Sources/Screen/Home/LedgerListViewController.swift`
  - `hero` / `target` / `choosable`：`:22-32`；`choosable` 排除已结束的旅行（`:23`）。
  - 数据：`:115-157` 每本算一次 stats、settlement、今天的 stats、人数、最后商户和 plans，按 `touchedAt` 排序。
  - 列表：`reload()` `:357-388`；分组标题写死「其他旅行 / 长期账本」（`:339`）；空状态只在 `rows.isEmpty` 时出现（`:381`），全部归档时首屏只剩「已完成」一行。
  - 「+」菜单：「新建账本」「加入附近的账本」（`:46-51`）。
  - 长按菜单「记一笔到这里」聚焦 AI 输入框（`:420`，`+Composer.swift:144-149`）。
- 大卡片 `App/Sources/Screen/Home/LedgerHeroView.swift`：出发前只有四格进度和「打开行程」（`:24-33`）；旅行中 / 无日期都走 `live`（`:53-86`），无日期账本实际上从不上大卡片。
- 输入框：`LedgerListViewController+Composer.swift:94-132`，`showsAttachments` 只在有目标时为真（`:124`）；发送失败弹「暂时无法完成」（`:80-83`，03 改）。
- 空状态 `App/Sources/Screen/Home/LedgerListView.swift`：「从第一笔开始 / 创建第一个账本」。
- 占位：`App/Sources/Screen/Chat/ChatScope.swift:27-32`，无日期账本是「说一笔消费…」。

## 4. 设计

### 4.1 选择逻辑（LedgerDomain）

`TripHome` 扩展，旧签名保留默认参数，现有调用和测试不动：

```swift
public static let returnWindow = 14

public static func featured(_ ledgers: [Ledger], open: Set<EntityID> = [], lastOpened: EntityID? = nil,
                            activity: [EntityID: Date] = [:], now: Date) -> Ledger?
public static func isReturned(_ ledger: Ledger, open: Set<EntityID>, now: Date) -> Bool
public static func choosable(_ ledgers: [Ledger], writable: Set<EntityID>, open: Set<EntityID>, now: Date) -> [Ledger]
public static func target(_ choice: HomeTarget?, ledgers: [Ledger], writable: Set<EntityID>, open: Set<EntityID> = [],
                          lastOpened: EntityID? = nil, activity: [EntityID: Date] = [:], now: Date) -> Ledger?
```

- `featured`：依次取进行中（开始最晚）、即将出发（出发最早）、`isReturned`（结束最晚）、无日期账本（`lastOpened` → `activity` 最新 → `createdAt` 最新）。
- `isReturned`：`TripStage == .finished`，旅行时区里今天距 `endsOn` ≤ `returnWindow` 天，且 `open.contains(id)`。
- `choosable`：未删除、未归档、可写，且是无日期账本、或未结束的旅行、或 `isReturned`。排序：进行中、即将出发、回来后、账本（按 `activity` 新到旧）。
- `target`：显式选择仍有效就用它，否则等于 `featured(可写的…)`；`nil` 表示「新旅行」。

### 4.2 首屏数据

`LedgerHomeRow`（`LedgerHomeRow.swift:4-25`）加字段，查询在现有 observation 里（`LedgerListViewController.swift:115-157`）：

| 字段 | 只对 | 来源 |
|---|---|---|
| `open: Bool` | 已结束的旅行 | `net != 0` 或缺汇率，或 `openItems > 0` |
| `openItems: Int` | 已结束的旅行 | 新增 `LedgerStore.openReceiptCount(db, ledgerId:)`：用 `ReceiptStore` 的共用「未处理」条件数小票，只读同步过来的数据 |
| `month: Money` | 无日期账本 | `fetchStats(db, ledgerId:, in: 本月)`（`StatsStore.swift:49`）各分类合计；本月按 `Calendar.current` |
| `monthShares: [(category, Money)]` | 无日期账本 | 同上，按金额取前 3 个分类，其余合成「其他」 |
| `todayItems: [(merchant, Money)]` | 无日期账本 | 今天的消费，最多 3 条，按 `occurredAt` 倒序；金额用消费自己的币种（`expenseLine.amountMinor` 合计） |
| `lastActivity: Date?` | 全部 | 已有的 `touched`（`:138-141`），改名沿用 |

`hero`、`target`、`choosable` 改为把 `open`、`UserDefaults "lastOpenedLedger"`、`lastActivity` 传给 4.1 的函数。

### 4.3 大卡片

`LedgerHeroView` 按类型分四种，外框、封面 overhang、标题行不变（`:14-50`）。

**出发前**（`TripStage.upcoming`）：标题行 caption「出发前 · 还有 N 天」；四格进度不变；底部一行：「记一笔」「拍小票」（同现在 `live` 里的样式，`:72-83`）+ Spacer +「打开行程」（主色胶囊）。去掉成员头像。

**旅行中**（`.inProgress`）：不变（`KnotCord`、接下来、今天 / 我的余额、记一笔 / 拍小票）。

**回来后**（`isReturned`）：
- caption「回来了 · M月D日结束」，副标题「N 人 · D 天 · 共 X」（X 为结算币种合计 `row.total`）。
- 一个大数字：`你应收` / `你应付` + 金额（`tone` 配色同现在 `balanceTint`）；余额为 0 时显示「已两清」。
- `openItems > 0` 时一行 `.secondary`：「还有 N 张小票没处理」。
- 底部：「记一笔」「拍小票」（补记用，总 spec §6.4）+ Spacer +「结清」（主色）；余额为 0 时「结清」换成「标记为已完成」。打开行程靠点整张卡片，不单独放按钮（画布 ⑤ 第 1 屏的「打开行程」按钮按此去掉）。

**账本**（无日期）：
- caption「本月 · M月」，用 `Color.kin`（设计规范：非旅行账本用金色）；标题是账本名；副标题「N 人」。
- 大数字「本月支出」`row.month`（rounded、`monospacedDigit`）。多人账本且我的余额 ≠ 0 时，右侧并排一个「你应收 / 应付」stat（复用 `stat()`，`:174-185`）。
- `month > 0` 时：分类占比条（高 8pt 圆角胶囊，按 `monthShares` 分段，颜色用 `CategoryStyle.color(for:)`，「其他」用 `.tertiary`），下方一行图例「餐饮 52% · 交通 21% · 购物 17%」。
- 今天有消费时：分隔线 +「今天」小标题 + 最多 3 行「商户 … 金额」。
- 本月没有消费时：一行 `.secondary`「在下面说一笔，比如「午饭 35」，或者拍张小票。」
- 底部：「记一笔」「拍小票」。

整张卡片点击仍打开该账本（`didSelectItemAt`，`:401-410`）。

### 4.4 大卡片下面的出门入口

条件：大卡片是账本，且 `otherTrips` 里没有进行中或即将出发的旅行。在 hero section 里加一个 `.tripPrompt` item：`cardBackground` 行，左「要出门？」，右两个文字按钮「说说去哪」「自己填」。

- 说说去哪：`targetChoice = .newTrip`、`targetChosenExplicitly = true`，`updateComposer()`，`composer.focusInput(true)`。
- 自己填：打开 04 的新旅行表单。

### 4.5 列表

`reload()` 改为：

1. hero（+ `.tripPrompt`）。
2. 旅行：`otherTrips`（不含大卡片）。标题：大卡片是旅行时「其他旅行」，否则「旅行」。已结束且 `open` 的行右侧显示应收 / 应付（`LedgerHomeRowView` 现有逻辑）。
3. 账本：无日期、不是大卡片的。标题「账本」。
4. 已完成：折叠行文案「已完成 · N」（去掉「本」，旅行和账本都在里面）。
5. 空状态：当 `active.isEmpty`（没有未归档的）时出现，不再要求 `rows.isEmpty`，所以全部归档时也有起点。

### 4.6 空状态

`LedgerHomeEmptyView`（`LedgerListView.swift`）改成旅行空状态，两种标题：

| 条件 | 标题 | 正文 |
|---|---|---|
| 没有任何已归档 | 第一趟旅行，从一句话开始 | 说去哪、几天、和谁，我帮你搭好每天的框架。路上拍张小票，钱就记好、分好。 |
| 有已归档 | 下一趟去哪？ | 说去哪、几天、和谁，我帮你搭好每天的框架。 |

- 吉祥物图保留。
- 两个按钮并排：「说说去哪」（`borderedProminent`）、「自己填」（`bordered`）。行为同 4.4。
- 卡片下方一行：「也记日常开销？」+ 文字按钮「加一本日常」→ 用 profile 名建「日常」（复用 01 的建法，抽成 `DailyLedger.create(store:)` 放在 `FirstLaunch.swift`）。profile 没名字时（理论上只有跳过了欢迎屏的旧安装）先弹 01 的欢迎屏。

### 4.7 输入框

视觉稿：Design 画布「Composer 形态」（https://claude.ai/artifact/U1S2faf4jKdfzPK6XsQFuA）的「D · 目标 + 附件 chip 同一行」。

- 目标默认值、菜单用 4.1 的 `target` / `choosable`（替换 `LedgerListViewController.swift:22-29`）。菜单分两组：旅行（进行中 / 即将出发 / 回来后）、账本；最后一组「新旅行」。
- 目标 chip（`targetButton`）常驻输入框上方：收起和输入中都显示、位置不变。输入中卡片里不再放目标按钮（首页 `modelTitle` 为空）。
- 「+」一直显示，「新旅行」也有（`showsAttachments` 恒为真）。菜单「拍照」「照片图库」；选中的照片不建小票，作为附件暂存，发送时和文字一起成为一条消息（`startMessage(_:images:)`）。图库可多选，最多 4 张；满 4 张后菜单项置灰。
- 附件 chip 和目标 chip 在同一行，中间一条竖线。目标 chip 是玻璃 + ⌃⌄；附件 chip 是实底、左侧缩略图、中间拍摄时间（今天 / 昨天 HH:mm，更早 M月d日 HH:mm，跨年加年份；读 EXIF `DateTimeOriginal`，相机拍的用拍摄时刻，读不到用选取时刻）、右侧 × 移除。一行放不下时整行横向滚动。
- 只有附件、没有文字也能发送。发送后清空附件；切换目标不清空。
- 这一行属于 `ChatComposerView`（`leadingChip` 放目标 chip，附件 chip 跟在后面）。对话页的输入框同样：「+」暂存照片成 chip，没有目标 chip，只在有附件时出现这一行。
- 直接建小票的入口仍是大卡片「拍小票」和账本页的「+」。账本页输入框里若带着从对话页留下的附件 chip，发送时一起发出。
- 无日期账本的占位改为「记一笔，比如「午饭 35」」（`ChatScope.swift:30`）。
- AI 不可用时，`bottomBar` 最上面插入 03 定义的提示行（组件与显示条件以 03 为准），在 `targetRow` 之上；键盘弹起时也保留。

### 4.8 「+」菜单

`LedgerListViewController.swift:46-51` 改为三项：

| 标题 | 图标 | 行为 |
|---|---|---|
| 新旅行 | `airplane` | 04 的新旅行表单 |
| 新账本 | `book.closed` | 04 的新账本表单 |
| 加入附近的旅行或账本 | `person.2.wave.2` | `JoinNearbyViewController`（不变） |

### 4.9 长按菜单

`:412-429`：「记一笔到这里」→「记一笔」（`square.and.pencil`），调用 `writeManually(in:)`；「账本设置」按类型显示「旅行设置」或「账本设置」。删除 `compose(in:)`（`+Composer.swift:144-149`），它没有别的调用。

### 4.10 回来后的「结清」

`LedgerViewController.init(ledger:receiptSource:)`（`LedgerViewController.swift:69`）加 `opensSettlement: Bool = false`；为真时在第一次 `viewDidAppear` 调用现有 `showSettlement()`（`:256-261`）。首屏「结清」推入 `LedgerViewController(ledger:, opensSettlement: true)` 并记 `lastOpenedLedger`。

## 5. 文案

| 位置 | 旧 | 新 |
|---|---|---|
| 分组标题 | 其他旅行 / 长期账本 | 其他旅行（或 旅行）/ 账本 |
| 已完成折叠 | 已完成 · N 本 | 已完成 · N |
| 「+」菜单 | 新建账本 / 加入附近的账本 | 新旅行 / 新账本 / 加入附近的旅行或账本 |
| 长按 | 记一笔到这里 | 记一笔 |
| 空状态 | 从第一笔开始 / 创建第一个账本 | 见 4.6 |
| 出门入口 | — | 要出门？· 说说去哪 · 自己填 |
| 回来后 | — | 回来了 · M月D日结束 / 还有 N 张小票没处理 / 结清 / 标记为已完成 |
| 账本大卡片 | — | 本月 · M月 / 本月支出 / 今天 |
| 无日期占位 | 说一笔消费… | 记一笔，比如「午饭 35」 |

## 6. 测试

- `TripHomeTests`（LedgerDomain）：
  - 顺序：进行中 > 即将出发 > 回来后 > 账本。
  - 回来后：结束第 13 天且 open → 命中；第 15 天 → 不命中；open 为假 → 不命中；按旅行时区算天数。
  - 账本：`lastOpened` 命中；`lastOpened` 指向旅行或已归档时退到 `activity` 最新；都没有时取 `createdAt` 最新。
  - `choosable`：包含回来后和无日期账本，排除已结束且已结清的旅行、只读、已归档。
  - `target`：显式选择失效（被归档）时回到默认。
- `LedgerStoreTests`（LedgerPersistence）：`openReceiptCount` 统计未入账、未挂行程的小票；入账或挂到 plan 后减少；从同步 action 写入的小票同样计数。
- XCUITest：总 spec §9 第 1、2 条覆盖账本大卡片和出发前大卡片；补一条：全部归档后首屏出现「下一趟去哪？」。

## 7. 实现顺序

1. `TripHome` 扩展 + 测试。
2. `openReceiptCount` + 测试；`LedgerHomeRow` 新字段和查询。
3. `reload()`、分组标题、空状态条件；`LedgerHomeEmptyView` 改版。
4. `LedgerHeroView` 四种样式、`.tripPrompt`。
5. 输入框目标、占位；「+」菜单；长按菜单；`opensSettlement`。
6. 接 03 的提示行、04 的表单入口（两者合入后）。

## 7a. 与其他子 spec 的接口

- 01：`DailyLedger.create(store:)`、欢迎屏弹出方法。
- 03：AI 提示行组件，插入点 `bottomBar` 顶部。
- 04：新旅行 / 新账本表单的入口方法（本 spec 只调用）。

## 8. 不做

- 日常的预算、环比、报表（总 spec §10）。
- 首屏对话的独立入口。
- 大卡片左右滑动切换多本。

## 9. 待定

无。「回来后」只看同步数据（余额、汇率、小票），所有成员、所有设备结果一致。
