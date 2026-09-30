# 第 1 批行程：新首屏、行程框架卡、想去卡

日期：2026-09-30。状态：待评审。
上游：[Roadmap](../../../ROADMAP.md) 阶段 1（1d 的起念与找灵感部分）、[阶段 1a：Plan 与 Journey](2026-09-30-journey-plan-design.md)、[Agent Chat Spec](2026-09-23-agent-chat-design.md)。
视觉稿：Design 画布「Musubicho Trip Agent」（https://claude.ai/artifact/1wbsrKtBRFk4WDJwW8pqpv）。本批对应「新首屏」一排的两个 artboard，以及第二排的 ① 起念、② 找灵感。

## 1. 目标

App 往旅游 App 走：首屏围绕「下一趟旅行」展开，一趟旅行从起念到回来都在同一个会话里完成。第 1 批让出发前的第一步能用起来：在首屏说想去哪，Agent 搭出行程框架并建好这趟旅行；在这趟旅行的会话里问还能去哪，Agent 联网搜索后给出一张可勾选的想去卡片。

本批范围：

- 新首屏：大卡片是下一趟（或进行中的）旅行，下面是其他旅行和长期账本；输入框的 chip 决定进哪个会话。
- ① 行程框架卡：扩展现有的新建账本卡片，带时区和住宿分段。
- ② 想去卡：新工具 `propose_plans`，本批只做新增。
- Agent 能读到 plan，并按旅行阶段组织上下文。

不做：

- 第 2 批：截图导入整份行程单（复用 `propose_plans`）。
- 第 3 批：排一天，包括路上时间、修改和取消已有 plan。
- 1b 地图；阶段 2 以后的现实事件、主动提醒、回忆。
- 首屏旅行中大卡片的「几点出发」、首屏的主动提醒入口。

## 2. 已确认决策

| 问题 | 决策 |
|---|---|
| 旅行与账本 | 不新建实体。设了日期的账本就是一趟旅行（沿用 Roadmap 决策），没有日期的是长期账本；给账本设上或去掉日期就会切换。 |
| 首屏 | 下一趟旅行的大卡片加上其他旅行和长期账本的列表（原「首屏」与「旅行列表」两种方案合并）。 |
| 会话 | 输入框 chip 选中哪趟旅行或账本，输入就进它的账本对话，也就是在 Journey 里聊的同一个会话。选「新旅行」进首屏对话，首屏对话只用来起念和建新账本，不再跨账本记账。 |
| 起念入口 | 在首屏「新旅行」里。扩展现有 `propose_ledger`，不新增工具。 |
| 住宿分段 | 建行程时生成未订的住宿 plan（没有具体酒店和预订号），之后订好酒店更新这一条，不再新建。 |
| 想去 | 新工具 `propose_plans`，通用的「新增一或多条 plan」，第 2、3 批复用。没有日期的就是想去。 |
| 上下文 | 按阶段侧重，分节只重发变化的部分，有上限。 |

## 3. 新首屏

在现有首屏（`LedgerListViewController`、`LedgerHeroView`、`LedgerHomeRow`）上改，不新建页面。

### 3.1 大卡片选哪趟

1. 进行中：按账本自己的时区（`ledger.timeZone`，为空用手机时区），今天落在 `startsOn…endsOn` 之间。多趟同时进行时取开始最晚的。
2. 否则：`startsOn` 在今天之后、最早出发的那趟。
3. 都没有：没有大卡片，首屏进入「新旅行 · 想去哪？」状态。

没有日期的账本永远不上大卡片。已归档、已删除的不参与。

### 3.2 大卡片的两种状态

出发前：

- 标题行：`出发前 · 还有 N 天`，旅行名称，`N 人 · 日期 · 结算币种`。
- 四格进度，全部从 plan 数出来：
  - 框架：有日期即「已定」。
  - 想去：没有 `startDate` 的未取消 plan 数。
  - 机票 · 酒店：未订的交通（`flight`/`train`/`bus`）和住宿 plan 数；住宿没有 `placeId` 且没有 `confirmation` 算未订，交通没有 `confirmation` 算未订。全部订好显示「已订」。
  - 每天安排：有至少一条带时刻、非住宿、未取消 plan 的天数 / 总天数。
- 成员头像，「打开行程」按钮（进 Journey）。

旅行中：沿用现有 hero（第几日、`KnotCord`、今天、我的余额、记一笔、拍小票），在 `KnotCord` 下面加「接下来」：今天下一条未开始、未取消、带时刻的 plan，显示时刻、标题，右边导航按钮（用 plan 的地点打开地图 App，没有地点就不显示按钮）。今天没有剩余的 plan 就不显示这一块。

### 3.3 列表

- 其他旅行：除大卡片外的旅行账本，先即将出发（按出发日期升序），再已结束（按结束日期降序）。已结束且有未结清金额的在右侧显示我的应收或应付。
- 长期账本：没有日期的账本，保持现在的行样式。

旅行结束后自动从大卡片落到其他旅行。

### 3.4 输入框与会话

- chip 的选项：大卡片那趟、其他进行中和即将出发的旅行、长期账本、「新旅行」。默认大卡片那趟，没有时默认「新旅行」。
- 选中旅行或账本：发送后打开该账本的账本对话（`ChatViewController(scope: .ledger…)`），和从 Journey 进入的是同一个会话。
- 选中「新旅行」：打开首屏对话（`scope: .home`），空状态显示「想去哪？说说去哪、几天、和谁」。
- 首屏对话的提示词去掉「记一笔并在 ledger 里填账本名称」，只保留起念和建新账本。`propose_expense` 从首屏工具里移除；首屏的 `defaultTargetId` 随之不用。

## 4. ① 行程框架卡

### 4.1 工具

`propose_ledger`（仅首屏对话）增加两个可选字段：

- `timeZone`：目的地的 IANA 时区，Agent 按目的地推断（冲绳 → `Asia/Tokyo`）。不填用手机时区（现状）。
- `stays`：`[{ area, checkIn, checkOut }]`，日期 `yyyy-MM-dd`。

提示词补充：用户说了去哪、几天时，按目的地填 `timeZone`；用户说了住哪几晚才填 `stays`，不要替用户编住宿分段。

### 4.2 校验

harness（TS `decodeLedgerProposal`）和 Swift `LedgerProposal.decode` 做同样的校验，失败时把原因回给 Agent：

- `timeZone` 必须是有效的 IANA 时区。
- `stays` 只在有 `startsOn` 和 `endsOn` 时允许；每段 `area` 非空、`checkOut` 晚于 `checkIn`、落在 `startsOn…endsOn` 之内；各段不重叠。

### 4.3 卡片

改 `LedgerProposalCardView`：

- 有日期：标题行（名称 + `N 天 M 晚`）、日期、时区（「日本时间，比上海快 1 小时」，相对手机时区；相同时区不显示这一行）、成员、「住在哪」按天分段的条（有 `stays` 才显示）。主按钮「建立行程」。
- 没有日期：保持现在的「创建账本」卡片。
- 「改一下」保持现状：在输入框填入「改一下：」。

### 4.4 确认

在现有 `session.acceptLedger` 的同一个事务里：

1. 按现有路径建账本，写入 `ledger.timeZone`。
2. 每段住宿建一条 `lodging` plan：标题 `\(area)住宿`，`startDate = checkIn`，`endDate = checkOut`，时刻和时区为空，没有地点和预订号。

确认后卡片显示「已建立 · 打开」。新旅行符合 3.1 的条件时成为大卡片，chip 切到它，下一句进这趟的账本对话；账本对话已通过 `referenceConversationId` 引用首屏对话，起念的上下文可以接上。

`CreateLedgerAssistant`（新建账本表单的 AI 填写）用自己的 schema，不加 `stays`。服务端只记录卡片已确认，建账本和 plan 仍在手机上完成并同步。

## 5. ② 想去卡：`propose_plans`

### 5.1 工具

`propose_plans`，卡片名「行程卡片」，仅账本对话。参数：

```json
{
  "plans": [
    {
      "kind": "sight",
      "title": "古宇利岛",
      "place": { "name": "古宇利岛", "area": "今归仁" },
      "note": "开车过跨海大桥",
      "startDate": "2027-01-11",
      "startTime": "09:30",
      "endDate": null,
      "endTime": null
    }
  ]
}
```

- `kind`：`flight` `train` `bus` `lodging` `meal` `sight` `other`。
- `place`、`note`、日期和时刻都可选。没有 `startDate` 的是想去；有日期的直接排进那天。
- 每张卡片 1 到 8 条。

本批只做新增。修改、取消已有 plan 在第 3 批加进同一个工具。

### 5.2 校验

在 harness 的 `validateTool` 里，失败时把原因回给 Agent：

- `kind` 合法，`title` 非空，日期 `yyyy-MM-dd`、时刻 `HH:mm` 格式正确，结束不早于开始。
- 有日期的必须落在账本的 `startsOn…endsOn` 之内（账本没有日期时不限制）。
- 不重复：标题（去掉首尾空白、不区分大小写）和已有未删除 plan 相同，或同一张卡片里重复，就失败，提示「「X」已经在行程里」。

### 5.3 提示词

账本对话补充：

- 用户问去哪玩、吃什么、附近还有什么时，能联网搜索就先搜，然后用 `propose_plans` 给出，不要只在文字里列。一般 3 到 6 条，不重复已有的 plan。
- 需要预约、最后入场时间、休息日等写进 `note`，回复里说明是搜索得到的。

本地 Agent（自带 key）没有联网搜索，靠模型已有的知识。

### 5.4 卡片

新卡片视图，样式见 ② artboard：

- 标题：全部没有日期时是「想去 · N 项」，否则「行程 · N 项」。
- 每行：类型图标、标题、`类型 · area · note`，右侧勾选框，默认全选。有日期的行在左侧显示日期和时刻。
- 底部：「加入 N 项」（N 随勾选变化，0 时禁用）、「都不要」（忽略卡片）。
- 确认后：「已加入 N 项 · 打开行程」。未勾选的不加，也不再显示。

### 5.5 确认

1. 勾选的条目在一个事务里建成 plan，卡片标记为已确认。卡片确认接口 `/agent/cards/:id/accept` 在 `expenseId`、`ledgerId` 之外增加 `planIds`，本地模式同样记录。
2. 事务提交后在后台逐条查地点：用 `place.name + area` 走 `PlaceSearch`（MapKit 优先，国行查不到走 OSM）。只有一个把握大的结果时挂到 plan 上（`savePlan` 更新 `placeId`）；没有或有多个就不挂，用户可以在 plan 表单里选。确认本身不等网络。

## 6. Agent 上下文

### 6.1 数据

- `LedgerFacts` 增加 `plans: Row[]`（未删除）。
- 手机：`harnessLedgerFacts` 加 `SELECT * FROM plan WHERE ledgerId = ? AND deletedAt IS NULL ORDER BY startDate, startTime, rowid`。
- 服务端：`ReplicaService.readLedger` 加 `case 'plan'`，未删除的放进 `plans`。
- 概况里写明行程时区：「行程时区：Asia/Tokyo」。

### 6.2 阶段

按 `startsOn/endsOn` 和行程时区里的今天算：

- 出发前：「出发前，还有 N 天」。
- 旅行中：「旅行第 N 天（共 M 天）」。
- 回来后：「旅行已结束」。
- 没有日期：不写阶段，不出现行程一节（和现在一样）。

### 6.3 plan 的写法

一条一行：

```
- 1/10 周日 13:00 美ら海水族馆（游玩 · 本部；最后入馆 17:30）
- 1/8–1/10 那霸住宿（住宿 · 未订）
- 想去：古宇利岛（游玩 · 今归仁）
- 1/9 周六 浅草寺（游玩）[已取消]
```

按日期、时刻排，想去放最后。本批不带 plan id；第 3 批需要修改、取消时再加。

### 6.4 按阶段侧重

| 阶段 | 行程 | 钱 |
|---|---|---|
| 出发前 | 每天完整列出，再列想去 | 只写笔数和总额，不列最近 20 笔 |
| 旅行中 | 今天、明天带 note；其余每天一行、不带 note；想去只列标题 | 同现在：最近 20 笔、余额、建议结清 |
| 回来后 | 收成每天条数（「1/9 周六：4 项」） | 最近 20 笔和完整结算 |

余额所有阶段都保留。

### 6.5 上限

行程一节最多 80 行、约 4000 字。超出时从离今天最远的日子开始收成每天条数；想去超过 20 条时只列前 20 条，再写「还有 N 项想去」。

### 6.6 分节，只重发变化的部分

`ledgerMiddleware` 现在把整份账本状态作为一个 contribution（source `ledger-state`），任何变化都整份重发。拆成四节，各自 source：

- `ledger-state:overview`：名称、成员、我是谁、币种与汇率、行程时区、阶段、账本描述与日期。
- `ledger-state:money`：余额、建议结清、最近消费、按消费推算的住宿、未入账小票。
- `ledger-state:plans`：行程。
- `ledger-state:cards`：现有卡片状态。

每节只在自己的文本变了时重发。新 session 开始时四节都放在 `sessionStart`。旅行中「今天」变化会让行程一节每天最多重发一次。

## 7. 测试

- harness：
  - `propose_ledger` 的 `timeZone`、`stays` 解码与校验。
  - `propose_plans` 的类型、格式、日期范围、重复、条数上限。
  - 上下文文本快照：出发前、旅行中、回来后、没有日期四种；200 条 plan 时的上限。
  - middleware 只重发变化的那一节。
  - JSC 与 Node 的 parity fixture 重新生成。
- LedgerKit：
  - 确认行程框架卡后，账本时区和未订的住宿 plan 在同一事务落库。
  - 确认想去卡只建勾选的 plan，卡片记录 `planIds`。
  - `harnessLedgerFacts` 返回 `plans`。
  - 首屏大卡片选哪趟（进行中、即将出发、都没有、跨时区的今天）和四格进度的计数。
- 服务端：replica 的 `plans`；卡片确认接受 `planIds`。
- 真机 XCUITest（云端）：在首屏「新旅行」说一句起念，确认后首屏出现这趟旅行；在它的会话里问附近还能去哪，确认想去卡后 Journey 的想去里出现这些 plan。

## 8. 实现顺序

1. 上下文：`LedgerFacts.plans`（手机、服务端）、阶段、plan 写法、侧重、上限、分节重发。先做它，后面两张卡片的效果依赖 Agent 能看到 plan。
2. ② `propose_plans`：工具、校验、提示词、卡片、确认、`planIds`、后台查地点。
3. ① `propose_ledger` 扩展：字段、校验、卡片、确认时写时区和住宿 plan。
4. 新首屏：选大卡片、两种状态、列表分组、chip 与会话、首屏对话去掉记账。
5. 真机 XCUITest，部署服务端。
