# 04 · 新旅行、新账本与转换

日期：2026-10-01。状态：待评审。
上游：[整体操作链路调整（总 spec）](../2026-10-01-app-flow-design.md) 第 4 节说法、第 5 节「新建」「旅行 ↔ 账本」。
视觉稿：Design 画布「Musubicho 新用户流程」（https://claude.ai/artifact/XVwJWRKdVcUKJXJmzJkvFb）。「现状与提议」页「③ 新建账本」「C 新旅行表单」，「目标流程」页「⑥ 不用 AI · 合租和家庭账本」。

## 1. 目标

- 建什么由入口决定：「新旅行」和「新账本」是两张表单，表单里不切换类型。
- 旅行的日期必填，一眼看到「N 天 M 晚」；不会再默默建成一天的旅行或没日期的「旅行」。
- 「✓」不可点时，原因就在屏幕上。
- 币种用「当地用 / 回来按 … 结算」，账本只有一行「用」。
- 账本设置里加日期、去日期是明确的「转成旅行 / 转成账本」，有行程时先确认；改完后已打开的账本页立即更新。
- 给 01 提供不经过表单建「日常」的入口。

## 2. 已确认决策（本子 spec 新增）

| 问题 | 决策 |
|---|---|
| 表单实现 | 继续用一个 `CreateLedgerView`，加 `kind: .trip / .ledger` 初始化参数，不加切换控件。 |
| 日期选择 | 表单里两行「出发」「回来」。没选时右侧是 accent 文字「选择」，点了才换成紧凑 `DatePicker`（出发默认今天，回来默认等于出发）。不用自定义日历。 |
| 默认币种 | `Locale.current.currency?.identifier ?? "CNY"`，旅行的当地货币和结算货币默认都用它。 |
| 账本表单里 AI 给了日期 | 不写进表单，回复下方加一行「账本没有日期，要建旅行请用『新旅行』」。不改 harness。 |
| 转成账本 | 只清 `startsOn/endsOn`（现有 `setLedgerDates`），plan 保留；加回日期后行程恢复显示。 |
| 日常 | 01 直接调用 `store.createLedger(name: "日常", currency:, myName:)`，`type` 用默认值，封面按名字落到 `notebook`。 |

## 3. 现状

- 表单：`CreateLedgerView`（`App/Sources/Screen/Ledger/CreateLedgerView.swift`）。
  - 输入结构 `NewLedgerInput`（`:5-15`）。
  - 默认币种写死 `CNY`（`:27-28`），日期开关默认关、两个日期默认今天（`:29-31`）。
  - 标题「新建账本」，工具栏文字按钮「取消」「创建」（`:122-128`）。
  - 名称和描述（`:136-142`），描述占位是旅行示例。
  - 「成员」（`:143-160`）。
  - 「币种」两个 Picker「记账币种」「结算币种」（`:161-168`）。
  - 「日期」开关（`:169-177`）。
  - 没有 profile 时最下面「第一次使用 · 你的名字」（`:178-187`）；`canCreate` 要求名字（`:280-283`），所以「创建」在屏幕外原因下变灰。
  - AI 提案应用到表单（`:303-328`），会打开日期开关。
- 入口：首屏「+」菜单「新建账本」「加入附近的账本」（`Home/LedgerListViewController.swift:46-51`）；`createLedger()` 用 `type: input.cover ?? "trip"` 建好后 push 账本页（`:175-186`）。
- 存储：`LedgerStore.createLedger`（`Packages/LedgerKit/Sources/LedgerPersistence/LedgerStore.swift:48-55`）；`insertLedger` 在 profile 不存在时用 `myName` 建 profile，两者都没有就抛 `unknownMe`（`:57-66`）。
- 设置：`LedgerSettingsModel.dates / setDates`（`Ledger/LedgerSettingsView.swift:57-69`）；日期区是开关，打开即设成今天到今天，关闭直接清空，没有确认（`:159-179`）。存储 `setLedgerDates`（`LedgerPersistence/LedgerLifecycle.swift:24-31`）。
- 账本页：`let ledger` 与 `var tripLedger` 并存（`Ledger/LedgerViewController.swift:35-36`、`:72`）。观察到账本变化只更新 `tripLedger`（`LedgerViewController+Journey.swift:16`），头部卡片读的是 `ledger`（`LedgerViewController.swift:100-111`），输入框占位和名称只在 `configureBottomBar()` 里设（`:337-338`），所以改了日期后头部的第几天、结绳、占位都是旧的。占位文案按 `startsOn` 区分（`Chat/ChatScope.swift:30`）。

## 4. 设计

### 4.1 入口

- 首屏「+」菜单改为三项：「新旅行」（`suitcase`）、「新账本」（`book.closed`）、「加入附近的旅行或账本」（`person.2.wave.2`）。
- `createLedger()` 改为 `create(_ kind: CreateLedgerView.Kind)`，供「+」菜单、首屏空状态的「自己填」「建一个账本 / 加一本日常」（02）、就地登录面板的「先自己填」（03）调用。
- 建好后：旅行 push 账本页（05 的出发前页面）；账本 push 账本页。`type` 传 `input.cover ?? ""`（不再写死 `"trip"`；空字符串让封面按名字匹配，结果和现在一样）。

### 4.2 表单结构

导航栏：标题「新旅行」/「新账本」；左 `Button("取消", systemImage: "xmark")`，右 `Button("创建", systemImage: "checkmark")`，可点时 accent 底。

**新旅行**，自上而下：

1. 第一段：
   - `TextField("去哪儿，如「冲绳」")`。
   - 「出发」行、「回来」行（见 2 节日期选择）。「回来」的 `DatePicker` 限制 `in: 出发...`；改出发晚于回来时，回来跟着改成出发。
   - 两个日期都选了以后，段尾一行 secondary 文字「5 天 4 晚」（同一天为「1 天」）。
2. 「同行」段：
   - 第一行是自己：有 profile 时头像 +「你 · 名字」；没有 profile 时是 `TextField("你的名字")`，左侧占位头像。
   - 已添加的人，可左滑删除。
   - `TextField("添加同行的人")`，回车加入。
3. 「钱」段：`Picker("当地用")`、`Picker("回来按")`，选项文字「CODE 中文名」，第二个 Picker 的选项文字带「结算」，如「CNY 人民币结算」。改「当地用」时，如果两者原本相同，回来按的跟着改（沿用 `:162-165` 的逻辑）。
4. 「备注（可选）」段：`TextField("如「自驾，住那霸」", axis: .vertical)`，段尾说明「备注会告诉 AI，帮它判断地点、分类和默认分摊。」
5. 状态行（见 4.3）。

**新账本**：同上，但：

- 名称占位「账本名称，如「702 合租」」。
- 没有日期行。
- 「同行」改叫「一起记的人」，添加行「添加」。
- 「钱」段只有一行 `Picker("用")`，`settlementCurrency` 等于 `currency`。
- 备注占位「如「房租水电，按人头分」」。

去掉：「第一次使用」段、日期开关。

### 4.3 「✓」不可点的原因

`canCreate` 改为返回缺少的项：

```swift
private var missing: [String]   // 依次检查：名称、出发日期、回来日期（仅旅行）、你的名字（无 profile 时）
```

`missing` 非空时：

- 「✓」禁用。
- 第一段下方显示一行 secondary 文字：「还差：名称、日期」。日期两项合并显示成「日期」。这一段在新旅行和新账本里都在首屏可见，不会被键盘或滚动挡住。

`missing` 为空时这行消失。

### 4.4 AI 填表

- 底部输入框占位：新旅行「说说这趟旅行，帮你填…」；新账本「说说这个账本，帮你填…」。对话区空状态文字：新旅行「告诉我去哪、几天、和谁，我来帮你填写。」；新账本「告诉我记什么、和谁一起，我来帮你填写。」
- `apply(_:)`（`:303-328`）：
  - 新旅行：有日期就填进「出发」「回来」（视为已选）；没日期就保持未选。
  - 新账本：忽略提案里的日期；提案带了日期时，在最后一条 AI 回复下方加一行「账本没有日期，要建旅行请用「新旅行」」。
  - `myName`：没有 profile 时填进「你的名字」行。
- AI 不可用时走 03 的内联卡片。

### 4.5 输入结构

`NewLedgerInput` 保持字段不变（AI 的 `LedgerProposal` 也编码成它，见 `currentInput` `:297-301`）。`currentInput` 按 kind 输出：旅行一定有 `startsOn/endsOn`；账本两者为 nil，`settlementCurrency = currency`。

### 4.6 账本设置里的转换

替换 `LedgerSettingsView.swift:159-179` 的日期区：

- **账本（没有日期）**：一行按钮「加上日期，转成旅行」。点了在本段展开「出发」「回来」两行，规则同 4.2。两个都选了才调 `setDates`，然后本段变成旅行的样子。段尾说明「加上日期后，首页和账本页会按天显示行程。」
- **旅行（有日期）**：「出发」「回来」两个 `DatePicker`、「时区」Picker（保留 `:166-172`），最后一行 destructive 按钮「去掉日期，转成账本」。
  - 没有未删除的 plan：直接 `setDates(nil)`。
  - 有：`confirmationDialog`。标题「这趟旅行有 N 项行程」，说明「转成账本后行程不再显示，加回日期会恢复。」，按钮「转成账本」（destructive）、「取消」。
  - 段尾说明「时区用来安排行程的当地时间。」

`LedgerSettingsModel` 增加 `planCount`（从 snapshot 读 `LedgerStore.fetchPlans` 的条数；`snapshot` 已在观察账本，`fetchPlans` 加进同一个观察）。

### 4.7 账本页跟着日期变

把 `LedgerViewController` 的 `let ledger` 与 `var tripLedger` 合并成 `private(set) var ledger: Ledger`（root cause：两个副本只有一个被更新）。`observeJourney` 观察到新账本时：

1. `ledger = fresh`。
2. 调 `ledgerDidChange()`：
   - `bottomBar.placeholder = ChatScope.ledger(ledger).placeholder`，`bottomBar.modelTitle = ledger.name`。
   - `navigationItem.backButtonTitle = ledger.name`。
   - reconfigure `.balance`（沿用 `:571-572` 的写法），头部卡片重新读 `ledger`。
3. `applyFilter()`（现有），旅行 ↔ 账本切换时页面在 Journey 和流水之间切换。

所有 `tripLedger` 的引用改成 `ledger`（`LedgerViewController+Journey.swift:16`、`:24`、`:121`）。

### 4.8 给 01 的入口

App 侧加一个 `LedgerStore` 扩展，供第一次打开选「日常记账」时调用：

```swift
extension LedgerStore {
    func createDaily(myName: String) throws -> Ledger   // name "日常"，currency = 本地货币，无日期，无其他成员
}
```

放在 App 侧（`App/Sources/Screen/Home/` 或 01 的文件里），内部就是一行 `createLedger(name: "日常", currency: …, myName: myName).ledger`。不需要新的存储 API。

### 4.9 表单里的 AI 面板（2026-10-01 补，画布「表单里的 AI」F1 方案 B）

- 去掉整屏遮罩。对话是底部一块玻璃面板（和输入框同一种 Liquid Glass），默认约屏幕 40%，可拖高到 large；上面的表单不变暗、照常可滚、可编辑。
- 面板的最底部就是原来的输入框：输入框是面板的一部分，不是两个东西。
- 面板头一行：左「AI 只帮你填这趟旅行」/「AI 只帮你填这个账本」，右「收起 ⌄」。（替换「只帮你填写这份账本」。）
- AI 填进表单的字段沿用 `highlightedFields` 高亮一下，用户在面板上方看得到。
- 没登录时，AI 回复的位置是 09 的内联紧凑登录卡（09 合入前先用现有的内联卡）。
- 行程表单（`PlanAssistantBar`）用同一个面板，标题「AI 只帮你填这一项」。

**发送的接线动画**（一次完整的过渡，不是三个独立动画）：

1. 发送时，输入框里的文字变成用户气泡：用 `matchedGeometryEffect`（同一个 id）从输入框文字的位置移动、放大到面板里气泡的位置，同时输入框清空。
2. 面板从输入框的高度向上长到默认高度，和气泡移动用同一个 spring（约 0.45s、轻微回弹），气泡落位时面板刚好展开完。
3. 气泡落位后，下方出现 AI 的「正在想」三点；回复到达时三点原地换成回复文字（淡入），对应字段同时高亮。
4. 已经展开时再发送：只做第 1 步（气泡从输入框飞到对话末尾），面板高度不变，对话自动滚到底。
5. 收起：面板缩回，对话淡出。已有对话时，输入框上方保留把手和一行标题（左「AI 只帮你填…」，右「展开 ⌃」），点这一行或向上拖重新展开，不发送；没有对话时只剩输入框。再次发送时从第 1 步重新展开。
6. Reduce Motion：没有位移和缩放，气泡和面板直接淡入。

## 5. 文案

| 位置 | 旧 | 新 |
|---|---|---|
| 「+」菜单 | 新建账本 / 加入附近的账本 | 新旅行 / 新账本 / 加入附近的旅行或账本 |
| 标题 | 新建账本 | 新旅行 / 新账本 |
| 名称占位 | 账本名称 | 去哪儿，如「冲绳」 / 账本名称，如「702 合租」 |
| 成员段 | 成员 / 添加成员 | 同行 / 添加同行的人；一起记的人 / 添加 |
| 自己 | 我（名字）/ 第一次使用 · 你的名字 | 你 · 名字 / 你的名字（行内） |
| 币种段 | 币种 · 记账币种 / 结算币种 | 钱 · 当地用 / 回来按（选项「CNY 人民币结算」）；账本：钱 · 用 |
| 日期 | 日期 · 设置起止日期 | 出发 / 回来 / 选择 / N 天 M 晚 |
| 不可创建 | （无） | 还差：名称、日期、你的名字 |
| AI 面板标题 | 只帮你填写这份账本 | AI 只帮你填这趟旅行 / AI 只帮你填这个账本 / AI 只帮你填这一项（行程表单）；右侧「收起 ⌄」/ 收起后「展开 ⌃」 |
| 设置 · 无日期 | 设置起止日期（开关） | 加上日期，转成旅行 |
| 设置 · 有日期 | 设置起止日期（开关） | 去掉日期，转成账本 |
| 设置说明 | 设了起止日期的账本是旅行账本… | 加上日期后，首页和账本页会按天显示行程。/ 时区用来安排行程的当地时间。 |

## 6. 测试

- 单元（App 测试或 SwiftUI 视图模型抽出的纯函数）：`missing` 在各种组合下的结果；旅行同一天为「1 天」、11/1–11/5 为「5 天 4 晚」。
- LedgerKit：`createLedger` 不传日期、只有 `myName` 时建出 profile 和「日常」账本，封面落到 `notebook`。
- XCUITest（总 spec 第 9 节路径 2）：
  - 首屏「+」→「新旅行」：没填时 ✓ 不可点且能看到「还差：名称、日期」；填名称、选出发和回来后看到「5 天 4 晚」，✓ 可点；创建后进入旅行账本页。
  - 「+」→「新账本」：没有日期行，「钱」只有「用」。
  - 账本设置：旅行「去掉日期，转成账本」在有 plan 时出现确认；确认后返回账本页，页面已是流水，输入框占位是「记一笔，比如「午饭 35」」（02 §5），不需要重新进入。
  - 账本「加上日期，转成旅行」→ 返回后头部出现第几天 / 出发前，占位变成「记一笔，或问问行程…」。

## 7. 实现顺序

1. `LedgerViewController` 合并 `ledger` / `tripLedger` + `ledgerDidChange()`（独立修 bug，可先合）。
2. `CreateLedgerView` 加 `kind`、日期行、同行首行、钱段、状态行、导航符号。
3. 首屏「+」菜单与 `create(_:)`；`type` 不再写死。
4. `apply(_:)` 按 kind 处理日期。
5. 设置页转换与确认，`planCount`。
6. `createDaily(myName:)`。
7. XCUITest。

## 8. 不做

- 自定义区间日历（一次拖选出发到回来）。
- 账本表单 AI 的 harness 侧改动（只在 Swift 侧忽略日期）。
- 转成账本时删除或归档 plan。
- 时区在新建表单里显示（AI 路径的行程框架卡已处理；手动建的旅行用手机时区，可在设置里改）。

## 9. 待定

无。
