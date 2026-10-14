# 桌面小组件、锁屏小组件与控制中心

日期：2026-10-14  
状态：设计已在讨论中逐段确认（2026-10-14）；一期已实现（`feat/widgets`），模拟器验证了桌面 Small 实际渲染、点按冷启动进 plan、深链与设置页；Medium 实机、锁屏、控制中心与操作按钮待真机验证。二期 Large 未开始。UI 稿：Design 画布「Nyatabi Widgets」（https://claude.ai/artifact/9CRdCV53dDAP6jFtxG1vNn）。

## 1. 目标与边界

两件事：旅行中不开 App 也能看一眼「今天花了多少、下一站是什么」；随手记账的入口离手指更近（桌面按钮、锁屏、控制中心、操作按钮）。

成功标准：
- 小组件显示的账本和首页第一张大卡一致；记完一笔回到桌面，数字在几秒内更新。
- 跨过当地午夜、plan 开始时间这类时间点时，小组件不用打开 App 也能自己翻到正确内容。
- 锁屏默认看不到金额；加了 Face ID 锁的账本在任何小组件上都不露数据。

一期做：桌面 Small / Medium、锁屏矩形 / inline / 圆形、控制中心 3 个控件（含操作按钮）、App 设置页、未订阅锁定状态。  
二期做：桌面 Large（今天的 Journey 时间线，画布 P2）。  
不做：小组件里原地记账、同行实时位置、足迹类小组件、Watch complication、Live Activity。

## 2. 已定决策

| 编号 | 问题 | 决策 |
|---|---|---|
| W1 | 形态 | 桌面 Small、Medium（一期），Large（二期）；锁屏 inline、矩形、圆形；控制中心 + 操作按钮 |
| W2 | Pro | 桌面小组件和锁屏信息类（矩形、inline）属于 Pro。锁屏圆形入口和控制中心控件免费 |
| W3 | 未订阅 | 小组件照常可添加，显示锁定卡（抱锁本子的猫），点按打开付费墙 |
| W4 | 参数 | 账本（自动 / 指定一本）× 内容（自动 / 花费 / 行程）。Medium 另有 3 个按钮槽位；圆形入口只有「动作」一个参数 |
| W5 | 两趟旅行 | 账本 = 自动且有 ≥ 2 趟候选时，标题变成切换按钮「京都 · 1/2 ⇄」，点一下换下一趟，不打开 App |
| W6 | 内容语义 | 内容只决定主次：选中的占大字，另一个缩成底部一行；不适用时整块换成花费 |
| W7 | 数据通道 | App 写快照 JSON 到 App Group，再 `reloadAllTimelines`。小组件不读 SQLite |
| W8 | 隐私 | App 设置「在桌面显示金额」（默认开）、「在锁屏显示金额」（默认关）；关掉时金额显示 `••••`。加锁账本只显示名字和锁 |
| W9 | 币种 | 金额用账本的结算币种，和首页大卡一致（`LedgerStats` 已按 `settlementCurrency` 换算）。画布上「当地币种 / 本币」设置不做：App 没有全局本币，结算币种就是用户自己选的那个 |
| W10 | 吉祥物 | 桌面小组件里吉祥物探头：卡片圆角裁切 + 斜向渐变 mask + 0.28 透明度。着色 / 透明主屏模式（`widgetRenderingMode != .fullColor`）下隐藏 |
| W11 | 图标 | 桌面小组件按钮用 Musubi 彩色图标；锁屏和控制中心是系统单色渲染，用 SF Symbols（同导航栏规则） |

## 3. 体验

### 3.1 账本解析

- **自动**：用快照里的 `autoOrder`（App 按 `HomePicker.choosable` 的顺序写入：进行中 → 即将出发 → 结束 14 天内待结清 → 日常）取第一本。
- **切换候选**：`autoOrder` 里阶段是进行中或即将出发的旅行。候选 ≥ 2 时显示 ⇄ 按钮；按下后把选中的 id 写进 App Group defaults（`widget.autoPick`），只要它还在候选里就优先用它。
- **指定**：配置里选的那本。被删除或不在快照里时退回「自动」。
- 阶段按每个 timeline 条目自己的时间、用账本时区重新算（`TripStage`），所以午夜从「即将出发」翻到「第 1 天」不需要 App 在场。

### 3.2 内容 × 状态

| 账本状态 | 花费 | 行程 | 自动取 |
|---|---|---|---|
| 旅行中 | 今日合计 · N 笔；底部：下一站 | 下一站（时间、标题、相对时间、路线），今天没有剩余就显示下一天第一项；底部：今日合计 | 今天还有安排 → 行程，否则 → 花费 |
| 即将出发 | 已记合计；底部：还有 N 天出发 | 还有 N 天 + 第一项；底部：已记合计 | 行程 |
| 结束 14 天内 | 你还欠 / 应收（对方名字 + 人数）；已结清显示这趟总花费 | 不适用 → 花费 | 花费 |
| 日常 | 本月支出；底部：今天最近一笔 | 不适用 → 花费 | 花费 |

指定日常账本时，「内容」选项里不出现「行程」（`@IntentParameterDependency`）。

### 3.3 各形态

| 形态 | 参数 | 内容 | 点按 |
|---|---|---|---|
| Small | 账本、内容 | 主角 + 底部一行；可能有 ⇄ | 整块打开账本；⇄ 原地切换 |
| Medium | 账本、内容、按钮 1–3 | 左：主角 + 底部一行；右：3 个按钮（第一个朱色，其余中性） | 左边打开账本 / 对应 plan；按钮打开对应动作 |
| 锁屏矩形 | 账本、内容 | 只显示主角 | 打开账本 |
| 锁屏 inline | 账本、内容 | 一行：「京都 第 3 天 · 今日 JP¥••••」 | 打开账本 |
| 锁屏圆形 | 动作 | 拍小票 / 记一笔 / 问饭团 | 打开对应动作 |
| 控制中心 | 无（3 个独立控件） | 拍小票、记一笔、问饭团 | 打开对应动作；可绑操作按钮 |

按钮候选：记一笔、拍小票、问饭团、结清。默认 记一笔 / 拍小票 / 问饭团。

空状态（快照里没有账本）：「记第一笔」，点按打开 App 首页。锁定状态见 W3。

### 3.4 App 设置

「设置 → 小组件」，SwiftUI 表单，`pageBackground` + `cardBackground`：
- 「金额」分区：在桌面显示金额、在锁屏显示金额，footer 说明 `••••`。
- 未订阅时顶部一张卡：锁图标 tile、「小组件属于 Pro」、`.capsule(.primary)`「开通 Pro」打开付费墙；下方开关照常可调。
- 最后一段说明：显示哪个账本、按钮放什么，在桌面长按小组件 → 编辑小组件。

改动开关后立即 `reloadAllTimelines`。

## 4. 架构

### 4.1 目标与文件

```
App/Widget/
  Info.plist, NyatabiWidget.entitlements
  Sources/        NyatabiWidgetBundle、各 Widget、TimelineProvider、AppIntent、ControlWidget
  Shared/         WidgetSnapshot（Codable 模型）、WidgetStore（读写 App Group）、WidgetResolver（纯逻辑）、WidgetLink（深链）、各视图
  Resources/      WidgetAssets.xcassets（Mascot、LockMascot 两个 imageset）、Localizable.xcstrings
```

- `project.yml` 新增 `NyatabiWidget`（`app-extension`，`com.apple.widgetkit-extension`，bundle id `dev.innei.musubicho.widget`，App Group 同主 App），依赖 `LedgerKit/LedgerDomain`，额外编译 `App/Resources/MusubiIcons.xcassets`、`App/Resources/Colors.xcassets` 和 `App/NotificationService/Shared/LedgerLockPreferences.swift`。主 App 依赖它，并编译 `App/Widget/Shared`（视图也编进主 App，供调试画廊渲染）。
- 主 App 侧：`App/Sources/Features/Widget/`：`WidgetSnapshotWriter`、`WidgetRoute`、`WidgetSettingsView`。

### 4.2 快照

`<group>/Widget/snapshot.json`，原子写入：

```
WidgetSnapshot
  generatedAt, actorReady
  pro: { active, expiresAt? }          // lifetime → expiresAt = nil
  autoOrder: [EntityID]
  ledgers: [WidgetLedger]
WidgetLedger
  id, name, isTrip, cover, startsOn?, endsOn?, timeZone, currency
  locked                               // true 时以下数据全部为空
  day: String                          // 写快照时的当地日期，today* 只对这天有效
  todayTotal, todayCount, monthKey, monthTotal, total
  latest: { title, amount }?          // 今天最近一笔
  balance: { net, counterpart?, others } // net 为我的净额；0 = 已结清
  open                                 // HomeRow.open
  plans: [WidgetPlan]                  // 今天起未取消的 plan，按开始时间，最多 12 条
WidgetPlan
  id, kind, title, start: Date, route?   // route = 起点 → 终点（交通类）
```

- 数据来源复用 `HomeRow.fetchAll`（today / month / total / net / open / plans 已经算好）和 `HomePicker.choosable`；对方名字来自 `fetchSettlement(...).transfers`。
- `WidgetSnapshotWriter` 在 App 启动后对同一查询建 `ValueObservation`，去抖 1 秒，内容不变就不写；另外在 `BillingModel` 状态变化、账本锁变化、App 进后台时补写一次。写完调用 `WidgetCenter.shared.reloadAllTimelines()`。
- Pro 判断：`active && (expiresAt == nil || entryDate < expiresAt)`。App 没运行时订阅到期，小组件到点自己变成锁定卡。

### 4.3 Timeline

- `TimelineProvider` 读快照 + 当前配置，用 `WidgetResolver` 生成条目：现在、每个 plan 开始时刻（翻到下一站）、账本时区的下一个午夜（翻天、清零今日合计）、订阅到期时刻。最多 24 条，policy `.atEnd`。
- 条目日期 ≠ 快照 `day` 时，今日合计按 0、笔数 0 处理；月份同理。
- 相对时间用 `Text(date, style: .relative)` / `.offset` 一类系统自更新文本，不为倒计时额外造条目。

### 4.4 AppIntent

- `LedgerEntity`（`AppEntity`，`EntityQuery` 从快照读）+ `LedgerChoice`（自动 / 具体账本）。
- `ContentOption`：auto / spend / journey；`DynamicOptionsProvider` 依赖账本参数，日常账本时去掉 journey。
- `ShortcutAction`：expense / scan / chat / settle。
- `CycleTripIntent`：写 `widget.autoPick`，`WidgetCenter.reloadAllTimelines()`。
- 打开 App 的动作走深链：小组件内用 `Link` / `widgetURL`；控制中心、操作按钮用 `ControlWidgetButton` + `OpenShortcutIntent`（`openAppWhenRun`，App 与扩展都编译）。`perform` 把深链写进 App Group（`widget.pendingLink`），在 App 进程里同时发通知立即处理；App 回到前台时也会取走。不用 `OpenURLIntent`：社区报告它对自定义 scheme 不稳定。

### 4.5 深链

`nyatabi://widget/<action>?ledger=<id>&plan=<id>`，action ∈ open / expense / scan / chat / plan / settle / pro / home。`ledger` 缺省时用 `HomePicker.target`。`SceneDelegate` 的三个 URL 入口在交给 `JoinCoordinator` 之前先交给 `WidgetRoute`：
- 落地方式沿用 `CompanionRoute`：先过 `LedgerAccess` 锁，再 `setViewControllers([home, LedgerViewController])`。
- expense → `ExpenseFormViewController.present`；scan → 首页的扫描流程（相机）；chat → `openChat()`；plan → `openPlan(_:)`；settle → `showSettlement()`；pro → 付费墙。

## 5. 错误与边界

- 快照不存在或解码失败：显示空状态，不崩。
- 指定的账本被删：退回自动。
- 汇率缺失（`missingRates`）：金额后加「≈」，不隐藏。
- 账本加锁：只显示名字和锁图标，点按打开 App 走正常解锁。
- 小组件进程只读快照和 App Group defaults，不访问网络、不碰数据库。

## 6. 测试

- 单元测试（`App/Tests/WidgetResolverTests.swift`）：账本解析（自动、指定、切换、候选失效）、内容自动规则四种状态、翻天清零、Pro 到期、隐私遮挡、加锁账本、日常去掉行程选项。
- 快照测试：内存库造一趟旅行 + 日常，断言 `WidgetSnapshot` 字段。
- 深链测试：`WidgetLink` 编解码往返。
- 视觉：DEBUG 画廊 `-debug-open widget-gallery` 在 App 里渲染全部形态和状态，模拟器截图对照画布。真机上添加小组件、点按按钮、切换旅行各走一遍。
