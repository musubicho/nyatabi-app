# 阶段 1a：Plan 与 Journey

日期：2026-09-30。状态：已实现（2026-09-30）。偏离见第 11 节。
上游：[Roadmap](../../../ROADMAP.md) 阶段 1、[本地数据模型 Spec](2026-09-23-local-schema-design.md)、[账本详情页 Header 与筛选 Spec](2026-09-27-ledger-activity-filter-design.md)、[同步 action log](2026-09-28-sync-action-log-design.md)。
视觉稿：Design 画布「Musubicho Journey」（https://claude.ai/artifact/CKQawBxEnDf7PQVsXJqECk）。第一排是 Journey，第二排是 Plan 表单和「计划赶不上变化」。

## 1. 目标

用 Musubicho 规划下一趟真实旅行：出发前把航班、住宿、餐厅、景点排进每一天；旅行中在同一页看到今天的安排和花出去的钱；计划有变时几秒钟就能改完。

1a 的范围：

- 代码改名，让 `Activity` 这个词从代码里消失。
- 新实体 `plan`，外加 `expense.planId`、`ledger.timeZone` 两列。
- trip 账本的账本页改成 Journey：plan 和消费混排成一条时间流。
- Plan 的新增和详情 sheet，底部带 AI 输入栏（可以说一句话，也可以发截图），由 AI 帮忙填这一条。
- 长按快改，以及取消后保留记录。
- 消费挂到 plan 上。

不做（分别在后面的子阶段）：

- 1b：在地图上显示 plan。
- 1c：整份行程单或确认邮件一次生成多条 plan。
- 1d：在对话里排程，包括整天重排的调整卡片，以及天气和联网搜索工具。
- 阶段 2：记录几点到、NOW、按时间自动关联消费。

## 2. 已确认决策

| 问题 | 决策 |
|---|---|
| 实体名 | `Plan`，表名 `plan`，参照 TripIt。TravelOS spec 里的 Activity 对应这里的 Plan。 |
| 代码改名 | `ActivityViewController` → `LedgerViewController`，`ActivityRow` / `ActivityCells` → `LedgerRow` / `LedgerCells`，`ActivityFilter` → `ExpenseFilter`。`Screen/Activity/` 拆成 `Screen/Ledger/`（账本页 + 设置）和 `Screen/Receipt/`，首页文件（LedgerList、Hero、HomeRow、BrandMark）移到 `Screen/Home/`。 |
| 持久化名 | `Ledger`、`Participant`、`Member` 等已持久化的名字不改。界面上的「成员」对应的是 `Participant`；`Member` 是账号或设备对某个 Participant 的认领。 |
| 时间模型 | 存当地时间：日期 `YYYY-MM-DD` 和时刻 `HH:mm` 分开存，外加可空的 IANA 时区；时区为空时用 `ledger.timeZone`。需要绝对时间时再换算。 |
| 粒度 | 一行就是一件事。报团的一日游记成一条，细节写在 `note` 里。1a 不做分组；以后需要时再加可空的 `parentId`。 |
| 类型 | `flight` `train` `bus` `lodging` `meal` `sight` `other`。 |
| 想去 | `startDate` 为空就是「想去」，不另设状态列。 |
| 住宿 | 一次入住占一行。中间的「第 N 晚」由 Journey 推算，不单独存。 |
| 布局 | 方案 A「一条时间流」，就在现有账本页里扩展，不新建页面。原 ROADMAP 里的 Overview → Expenses 不做了：点筛选就是纯流水。 |
| 预付消费 | 挂到 plan 上的消费显示在 plan 下面；付款日和 plan 不是同一天时标出付款日，并且不在付款日那天重复显示。 |
| 变化 | 1a 做长按快改和 `canceledAt`。取消是对计划本身的、可以撤回的决定，所以放在 plan 上，按 LWW 合并。「几点到了」这类现场观察到阶段 2 再做。 |
| AI 入口 | 两个 Plan sheet 都照新建账本的样子，在底部放输入栏，可以发文字或截图。新增 `fill_plan_form` 工具，只填这一条，由用户确认后才写入。 |
| 兼容 | App 还在本地开发，不考虑旧版兼容（见 `AGENTS.md`）。 |

## 3. 数据

### 3.1 `plan` 表

| 列 | 类型 | 说明 |
|---|---|---|
| `id`、`ledgerId` | EntityID | 同 `expense` |
| `kind` | TEXT | 见上面的类型表 |
| `title` | TEXT NOT NULL | 去掉首尾空白后不能为空 |
| `placeId` | EntityID? | 地点；住宿就是酒店；交通是出发地 |
| `endPlaceId` | EntityID? | 只在交通类（flight / train / bus）用：到达地 |
| `startDate` | TEXT? | `YYYY-MM-DD`；为空表示「想去」 |
| `startTime` | TEXT? | `HH:mm`；为空表示当天待定 |
| `endDate` / `endTime` | TEXT? | 住宿是退房时间；交通是到达时间；其他类型可以用作结束时间 |
| `timeZone` | TEXT? | 开始时间的时区，为空时用 `ledger.timeZone` |
| `endTimeZone` | TEXT? | 结束时间的时区，为空时用 `timeZone` |
| `confirmation` | TEXT? | 航班号、订单号、座位，自由文本 |
| `note` | TEXT? | |
| `canceledAt` | Date? | 取消时间；为空表示有效 |
| `createdAt`、`updatedAt`、`deletedAt`、`version`、`createdBy`、`updatedBy` | | 同 `expense` |

校验放在存储入口：
- 标题不能为空。
- 有 `endDate` 就必须有 `startDate`。
- 住宿的 `endDate` 必须晚于 `startDate`。
- 两端都有时刻时，结束时间换算成绝对时间后要不早于开始时间。

`kind` 与字段的对应：界面按类型显示不同字段，但存储层不强制，换类型时不清空已经填过的字段。

### 3.2 其他改动

- `expense.planId`：EntityID?，没有外键约束。plan 删除（或是本地找不到这条 plan）时，这笔消费按「未关联」显示。
- `ledger.timeZone`：TEXT?。建 trip 账本时填设备当前时区，可以在账本设置里修改。它只决定两件事：plan 的默认时区，以及 Journey 里「今天」是哪一天。消费仍然按自己的 `expense.timeZone` 分天，这点不变。

### 3.3 同步

- `SyncEntity` 新增 `plan`，整条记录按 LWW 合并。`snapshot` 只包含 `plan` 这一张表；`validate` 沿用非 ledger 实体的 `ledgerId` 校验。
- 服务端：`SYNC_ENTITIES` 和 `schema.ts` 的 entity 枚举都加上 `plan`。服务端副本在 1a 不读取 plan；golden fixture 里补一条 plan action，用来确认服务端能接收并存下来。

## 4. Journey（trip 账本的账本页）

「trip 账本」指的是设了 `startsOn/endsOn` 的账本。其他账本完全不显示 plan 相关的内容。账本日期被清空后，已有的 plan 保留在数据库里，只是不显示。

### 4.1 分节与排序

- 从 `startsOn` 到 `endsOn` 的每一天都有一节，哪怕是空的。范围外的日子只要有消费或 plan 也各自成一节。最后是「想去」一节。
- 日期头：日期、「第 N 日」、当天合计，右侧一个 `+`（在这天新增 plan）。当天合计只算这一节里显示出来的消费，包括跟着 plan 显示的预付消费。
- 每个条目属于哪一天：plan 看 `startDate`；未关联的消费按现有逻辑，看 `occurredAt` 在它自己 `timeZone` 下的日期。
- 节内排序：
  1. 没有时刻的 plan 排在最前，按 `createdAt` 排。
  2. 其余条目按绝对时间混排：plan 用当地时间和时区换算，消费用 `occurredAt`。
  3. 「第 N 晚」行排在最后。

### 4.2 行

- **plan 行**：左侧时间，接着类型图标块，标题（用 600 字重，和消费的 500 区分），第二行是「类型 · 地点 · 备注摘要」。
  - 交通类的第二行写「出发地 → 到达地」，另起一行写「HH:mm 到达（东京时间）」；跨天的写「+1 天」。
- **挂在 plan 下的消费**：缩进显示在 plan 行下面，格式为「商户 · 分摊信息 · 金额」。付款日不是 plan 当天时，加上付款日，比如「10月3日」。
- **未关联的消费**：沿用 `ExpenseRowView`，另外在左侧加上时间。
- **住宿**：入住当天在入住时刻显示「XX 入住 · 住 N 晚」；中间每一天在节末显示「XX · 第 k 晚 / 共 N 晚」；退房当天在退房时刻显示「XX 退房」。
- **已取消的 plan**：留在原位，整行 50% 透明，标题和时间划掉，右侧写「已取消」，挂着的消费照常显示。
- **空的日子**：显示「还没安排 · 添加行程」。如果当天只有「第 N 晚」行，改成「白天还没安排 · 添加行程」。
- **想去**：列出 `startDate` 为空的 plan，不显示时间，点开进详情。

### 4.3 头部卡片与定位

- 出发前：标题上方的小字改为「出发前 N 天」，两个指标换成「已安排 N 项」和「已预付」（出发日之前付款的消费合计）。旅行中和结束后保持现在的样子。
- 打开页面时：出发前停在第一日；旅行中滚到今天那一节（「今天」按 `ledger.timeZone` 算）；结束后停在顶部。

### 4.4 筛选

有任何筛选条件或搜索词时，隐藏所有 plan 行、「第 N 晚」行、空日子和「想去」。挂在 plan 下的消费回到付款日显示，页面就退回现在的流水，其余筛选规则不变。

## 5. Plan sheet

新增和详情用同一个 SwiftUI sheet，组件和记账 sheet 共用。

- **顶部**：类型 chips（航班、火车、巴士、住宿、餐饮、游玩、其他），下面是大号标题输入框。
- **日期**：一个开关「先放进『想去』」，打开后隐藏所有日期和时间字段。
- **按类型显示的字段**：
  - 航班、火车、巴士：「出发」卡片（时间、地点、时区说明）和「到达」卡片（日期、时间、地点、时区说明）。时区说明写成「东京时间 · 快 1 小时」。
  - 住宿：入住日期和时间、退房日期和时间、酒店地点，并显示共几晚。
  - 餐饮、游玩、其他：日期、开始时间、可选的结束时间、地点。
- **地点**：复用 `PlaceSearch`，结果存进 `place`。
- **更多**：折叠起来，里面是订单号和备注。
- **详情态**：在同一个 sheet 里直接编辑，右上角是「完成」。下方依次是「这条行程的消费」（合计和列表）、「为此记一笔」、「删除行程」。删除沿用消费删除的撤销方式。
- **AI 输入栏**：见第 8 节。

## 6. 计划有变

长按 plan 行弹出菜单：

| 项 | 行为 | 何时出现 |
|---|---|---|
| 推迟 30 分钟 / 推迟 1 小时 | `startTime`（和 `endTime`）一起后移，跨过午夜时日期也一起进位 | 有 `startTime` |
| 改时间… | 打开详情 sheet，焦点放在时间上 | 已排日期 |
| 换到其他天… | 弹出日期选择（限定在旅行日期范围内），`endDate` 按原来的间隔一起平移 | 已排日期 |
| 放回「想去」 | 清空日期、时刻和时区 | 已排日期 |
| 排进某天… | 选一个日期 | 「想去」里的项 |
| 取消这项 / 恢复 | 设置或清空 `canceledAt` | 始终 |
| 删除 | 软删除，可以撤销 | 始终 |

改动之后不做连锁调整，也不检测冲突。整天重排是 1d 的调整卡片。

## 7. 消费关联到 plan

- 从 plan 详情点「为此记一笔」，新建的消费带上这个 `planId`，日期默认填 plan 那天。
- 记账 sheet 新增「行程」一行：列出这笔消费当天的 plan chips（已取消的排在最后），再加一个「无」，默认选「无」。
- `ExpenseProposal` 新增一个可空的 `planId`。Agent 的上下文里带上当天的 plan（id、时间、标题、地点），卡片上显示挂到了哪条 plan，确认前可以改。
- 关联关系的变化：
  - 消费改到另一天时，`planId` 不变。
  - plan 被取消时，消费仍然挂在它下面。
  - plan 被删除时，消费变回未关联。
  - 挂在「想去」（没排日期）的 plan 上的消费，仍按付款日显示；等 plan 排进某一天后，再跟着 plan 显示。

## 8. AI 填表：`fill_plan_form`

照搬新建账本的做法（`CreateLedgerAssistant`、`Packages/Harness/src/prompts/ledgerForm.ts` 里的 `fill_ledger_form`）：

- **输入**：用户的一句话或一张截图，加上当前表单的值、账本日期范围、`ledger.timeZone`、成员名。
- **输出**：表单字段的补丁，包括 kind、title、日期和时刻、时区、`confirmation`、`note`，以及出发和到达地点的 `PlaceHint`。地点由客户端用 `PlaceSearch` 解析成 `place`，规则和 `ExpenseProposal` 的地点匹配一样。
- **界面**：被改动的字段高亮显示，对话区可以收起，最后由用户按「添加」或「完成」提交。AI 从不直接写库。
- **两个 sheet 的输入栏提示**：
  - 新增：「说一句或发张截图，AI 只帮你填这一项」，占位文字如「25 号晚上 7 点叙々苑，4 个人」。
  - 详情：「告诉 AI 要改什么，改完你再确认」，占位文字如「推迟到 19:00」「改到后天」。
- **运行位置**：Cloud 模式和 LobeHub / 本地模式都支持，走的路径和新建账本助手一样。

## 9. 测试

领域层和持久化层都写自动化测试：

1. 时间：当地时间换算成绝对时间（包括跨时区航班的排序、`endTimeZone` 为空时回退到 `timeZone`）；推迟跨过午夜时日期进位。
2. 住宿：入住、第 k 晚、退房这些行的推算，包括只住 1 晚、以及入住日在旅行开始之前的情况。
3. Journey 组装：
   - 混排顺序，没有时刻的 plan 排最前；
   - 预付消费跟着 plan 显示，付款日上不再重复出现，当天合计也跟着 plan 算；
   - plan 删除后消费回到付款日；已取消的 plan 保留在原位；
   - 筛选时退回纯流水；
   - 空的日子和「白天还没安排」；
   - 非 trip 账本完全不显示 plan。
4. 存储校验：第 3.1 节的每一条规则。
5. 同步：两个数据库之间 plan 的 LWW 往返；`expense.planId`、`ledger.timeZone` 随各自实体一起同步；服务端能接收 plan action（fixture）。
6. `fill_plan_form`：用 harness 的 fixture 模型测文字和截图两种输入，检查输出补丁的格式。

最后在 booted 的 iPhone 18 Pro 模拟器上手动走一遍：建 trip 账本 → 手动加航班、住宿、餐厅 → 截图让 AI 填 → 记一笔挂到 plan 上 → 推迟、换天、取消、恢复 → 检查深色模式。

## 10. 实现顺序

大约 4–6 天。

0. 代码改名（纯机械改动，单独提交）。
1. 数据：迁移、`Plan` 实体、存储和校验、同步，以及服务端的枚举。
2. Journey 组装逻辑（纯函数，先写测试）和 UI。
3. Plan sheet（新增和详情）、长按菜单、`canceledAt`。
4. 记账 sheet 里的「行程」一行，「为此记一笔」，`ExpenseProposal.planId`。
5. `fill_plan_form` 和两个 sheet 的 AI 输入栏。

## 11. 实现时的偏离

- 出发前的头部卡片没有改：小字仍显示日期范围，指标仍是余额和累计消费。
- AI 填表后没有高亮被改动的字段；「改时间…」只打开 sheet，不会自动聚焦时间。
- 「换到其他天」用旅行日期的子菜单代替日期选择器，只能换到旅行范围内的日子。
- `ExpenseProposal.planId`（第 7 节第三条）挪到 1d：Agent 的账本上下文里还没有 plan。
- AI 填表沿用 `ledgerForm` 通道，请求里加 `kind: 'plan'`、`trip`、`images`，没有另起一条通道。
