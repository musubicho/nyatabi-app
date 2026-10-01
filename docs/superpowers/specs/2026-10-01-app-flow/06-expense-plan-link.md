# 06 记账自动挂到行程

日期：2026-10-01。状态：待评审。
上游：[整体操作链路调整（总 spec）](../2026-10-01-app-flow-design.md) 原则 4「钱跟着行程走」、[阶段 1a：Plan 与 Journey](../2026-09-30-journey-plan-design.md)（`expense.planId`、预付消费的显示）。
视觉稿：Design 画布「Musubicho 新用户流程」（https://claude.ai/artifact/XVwJWRKdVcUKJXJmzJkvFb）「目标流程」页 ④ 旅行中，第 3、4 屏。

## 1. 目标

在旅行里拍小票或者说一句话记账时，AI 生成的记账卡会写明这笔钱挂到哪条 plan 上，比如「挂到：13:00 美ら海水族館」。用户可以在卡片上改，确认后消费出现在 Journey 里那条 plan 下面。

手动表单已经能挂 plan（`App/Sources/Screen/Expense/ExpenseFormView.swift:212-244`）。缺的是 AI 这条主路径：旅行中大部分账走 AI，可现在 `propose_expense` 没有挂 plan 的字段，卡片也没有这一行。

## 2. 已确认决策（本子 spec 新增）

| 问题 | 决策 |
|---|---|
| 怎么指定 plan | 用标题，和 `propose_plan_changes` 一样（`definitions.ts:181-182`）：`plan` 是 `<plans>` 里的标题，同名时再加 `plan_date`。上下文里不加 plan id，`<plans>` 的写法不变，缓存前缀不受影响。 |
| 哪些账本有这个字段 | 只在 trip 账本（`ChatKind === 'trip'`，`turn.ts:175`）的 `propose_expense` schema 里有。没有日期的账本，schema 和提示词都不变。 |
| AI 能挂哪些 plan | 有日期、没取消、没删除的 plan。想去（没有日期）和已取消的不能挂，校验时报错，让模型去掉 `plan`。手动表单不受这条限制。 |
| 不确定时 | 不挂。用户在卡片上可以补选。 |
| 确认时 plan 已经没了 | 确认时按标题找不到（被删、被改名），就不挂，照常入账。不能因为挂不上而记不了账。 |
| 回来以后 | 旅行结束后 `<plans>` 只列每天的条数（`trip.ts:113-117`），模型看不到标题，所以不会自动挂；卡片上的选择器仍然可以手动挂。 |
| 服务端 | 不改卡片确认接口。`expense.planId` 随消费的 action 同步到副本，确认接口只记 `expenseId`（`agent.repository.ts:243-254`）。 |

## 3. 现状

- schema：`expenseSchema`（`Packages/Harness/src/tools/definitions.ts:15-76`）不含 plan，`toolDefinitions` 对 ledger 和 trip 用同一份（`definitions.ts:266-269`）。
- 上下文：`<plans>` 一行一条，写法是「日期 星期 时刻 标题 (类型 · 地点 · 已订…)」（`Packages/Harness/src/ledger/trip.ts:72-79`），不带 id。出发前和旅行中列出标题；旅行中只有今天、明天带 note（`trip.ts:120-121`）；回来后只有条数。
- 出发前 `<expenses>` 不发（`context.ts:84`）；`<expenses>` 的行也不写挂在哪条 plan 上（`context.ts:87-94`）。
- 卡片摘要 `cardSummary` 对记账卡只写商户和金额（`context.ts:182`）。
- 校验：`validateExpense`（`Packages/Harness/src/tools/validate.ts:75-159`），找 plan 的写法可以参照 `validatePlanChanges`（`validate.ts:313-349`）。
- Swift：`ExpenseProposal` 不含 plan（`Packages/LedgerKit/Sources/LedgerDomain/ExpenseProposal.swift:19-43`）；`draft(...)` 生成 `ExpenseDraft` 时不传 `planId`（`:128-133`），但 `ExpenseDraft` 本身已有 `planId`（`ExpenseDraft.swift:61-77`）。
- 确认：`ChatStore.acceptProposal`（`Packages/LedgerKit/Sources/LedgerPersistence/ChatStore.swift:128-170`）在一个事务里写消费、地点和小票。`PlanStore.validatePlan` 检查 plan 属于这本账、没删（`PlanStore.swift:125-128`）。
- 卡片：`ProposalCardView` 的 Grid 有付款、分摊、标价、备注、地点（`App/Sources/Screen/Chat/ProposalCardView.swift:188-201`）。地点的手动选择存在 `ChatViewController.placeOverrides`，确认时传给 `session.accept(message, place:)`（`ChatViewController.swift:230, 476-479`；`ChatSession.swift:146-155`）。

## 4. 设计

### 4.1 工具参数

trip 账本的 `propose_expense` 用 `tripExpenseSchema`，即 `expenseSchema` 加两个可选字段：

```ts
plan: text('Title of the plan in <plans> this expense belongs to; omit when unsure or none fits.'),
plan_date: text('Start date yyyy-MM-dd of that plan; only when two plans share the title.'),
```

`toolDefinitions('trip')` 用它，`'ledger'` 仍用 `expenseSchema`。工具定义按 kind 本来就不同（trip 多两个行程工具），所以不会多出一种缓存前缀。

### 4.2 提示词

在 `expenseInstructions` 后面加一段，只在 trip 下拼接（新常量 `tripExpenseInstructions`）：

```
In a trip, set plan to the plan in <plans> this expense belongs to, copying its title exactly:
- the plan whose date and time window contain occurred_at, or whose place matches the merchant or place;
- for a stay, the lodging plan covering that night;
- for prepaid flights, hotels, tickets or tours, the plan they pay for, even when paid on another day.
Only dated plans that are not canceled. Add plan_date only when two plans share the title. Leave plan out when unsure or nothing fits; never add a plan just for an expense.
```

### 4.3 校验（harness）

`validateExpense` 在 trip 账本（`facts.ledger.startsOn != null`）上，`plan` 有值时：

1. 在未删除的 plan 里按标题（去首尾空白、不区分大小写）找，有 `plan_date` 时再比 `startDate`。
2. 找不到：`找不到行程「X」`。多于一个：`有 N 个「X」，请用 plan_date 写明是哪一天的`。
3. 命中的是想去（`startDate == null`）：`「X」还没有日期，不能挂`；已取消：`「X」已取消，不能挂`。
4. 只有 `plan_date` 没有 `plan`：报卡片内容无法解析（`malformed`）。
5. 没有日期的账本带了 `plan`：`这个账本没有行程`。

找 plan 的写法抽成 `findPlan(plans, title, date)`，`validatePlanChanges` 也改用它（现在的逻辑在 `validate.ts:327-330`）。

### 4.4 Swift 解码与确认

- `ExpenseProposal` 加 `plan: String?` 和 `planDate: String?`（CodingKey `plan_date`）。
- LedgerDomain 加 `ExpenseProposal.matchPlan(in: [Plan]) -> Plan?`：规则与 4.3 第 1、3 条相同，必须唯一命中、有日期、没取消，否则返回 nil。标题比较复用 `PlanChangeProposal.Change.key`（`PlanChangeProposal.swift:63-65`，已是模块内可见）。
- `ChatStore.acceptProposal` 加参数 `plan: ProposalPlanChoice?`：
  - `.declined`：不挂。
  - `.plan(id)`：用户在卡片上选的 plan，先过 `PlanStore.validatePlan`。
  - nil：取 `proposal.matchPlan(in: PlanStore.fetchPlans(db, ledgerId:))`，找不到就不挂。
  - 结果写进 `draft.planId`，在同一个事务里插入。
- `ChatSession.accept(_:place:plan:)` 透传；`cloud?.accepted` 不变。

### 4.5 卡片

`ProposalCardView` 的 Grid 在「地点」前加一行「行程」，只在 trip 账本出现：

- 待确认：值是一个 Menu，标题是「13:00 美ら海水族館」（有时刻带时刻），没挂时是「不挂到行程」。菜单项是消费当天（按行程时区）的 plan，按时刻排序；当前选中的那条即使不在当天（比如预付）也列出来；最后一项是「不挂到行程」。
- 已确认：显示消费实际挂上的 plan（读 `expense.planId`），没挂就不显示这一行。
- 选择存在 `ChatViewController.planOverrides[message.id]`，写法和 `placeOverrides` 一样，确认时传给 `session.accept`。
- 「当天的 plan」从 `ExpenseFormView.dayPlans`（`ExpenseFormView.swift:212-216`）抽到 LedgerDomain 的 `Plan.choices(on day:, in plans:, keeping:)`，表单和卡片共用。日期按行程时区（`ledger.timeZone`）算；表单现在用的是消费时区，改用同一个函数后统一成行程时区。

### 4.6 上下文

- `<expenses>` 的行在消费挂了 plan 时加 `, for <plan title>`（`context.ts:89`），回答「美ら海花了多少」时不用猜。
- `cardSummary` 的记账卡在有 `plan` 时加 ` → <plan>`（`context.ts:182`），后续轮次能知道待确认的卡挂到哪里。
- `<plans>` 不变。

### 4.7 小票

拍小票走同一个 `propose_expense`，`occurred_at` 取小票上的时间，4.2 的规则直接适用，小票流程不用改。

## 5. 文案

| 位置 | 文案 |
|---|---|
| 卡片行标题 | 行程 |
| 没挂 | 不挂到行程 |
| 菜单末项 | 不挂到行程 |
| 校验错误 | 找不到行程「X」 / 有 N 个「X」，请用 plan_date 写明是哪一天的 / 「X」还没有日期，不能挂 / 「X」已取消，不能挂 / 这个账本没有行程 |

画布上写的「挂到」只在说明里用。卡片上和「付款」「分摊」「地点」并列，行标题用「行程」。

## 6. 测试与 eval

单元测试：

- harness `test/expensePlan.test.ts`：命中、同名要 `plan_date`、想去、已取消、找不到、无日期账本、只有 `plan_date`；trip 和 ledger 两种 kind 的 schema 快照。
- harness：`<expenses>` 的 `for` 后缀、`cardSummary` 的 ` → ` 后缀快照；重新生成 `fixtures/*/prompts.json` 和 parity fixture（`scripts/record-context-fixtures.mjs`）。
- LedgerKit：`matchPlan` 的各种情况；`acceptProposal` 在三种 `plan` 选择下写入正确的 `planId`；确认前 plan 被删时仍然入账、`planId` 为空；`Plan.choices` 的跨时区当天判断。

eval（按 `AGENTS.md`）：

- 脚本 `Packages/Harness/evals/expense-plan.ts`，写法照 `evals/plan-changes.ts`，模型从 `evals/support.ts` 的环境变量读取。
- 固定一趟冲绳旅行（5 天、12 条 plan，含一条想去、一条已取消、两条同名「午饭」在不同天），`now` 在第 2 天。12 个样本：
  - 时间落在某条 plan 里的文字记账（3 条）；
  - 商户就是 plan 地点（2 条）；
  - 酒店迷你吧挂住宿（1 条）；
  - 出发前预付门票（1 条）；
  - 同名 plan 要带 `plan_date`（1 条）；
  - 不该挂的便利店（2 条）；
  - 想去、已取消不该挂（2 条）。
- 指标：挂对率、该不挂时误挂数、校验失败后自我修正的次数。
- 结果放 `evals/results/<日期>-expense-plan/`（`summary.md` 写日期、模型、完整命令和表格，加原始 JSON），并在 `evals/README.md` 登记。
- 通过线：挂对 ≥ 10/12，误挂 0。达不到就改 4.2 的提示词，另起结果目录复测。

## 7. 实现顺序

1. harness：`findPlan`、schema、校验、提示词、上下文后缀，单元测试，重新生成 fixture。
2. LedgerKit：`ExpenseProposal` 字段、`matchPlan`、`Plan.choices`、`acceptProposal` 的参数与测试。
3. App：卡片「行程」行、`planOverrides`、`ChatSession.accept` 透传；表单改用 `Plan.choices`。
4. eval 实测，写 summary，在 `README` 登记。
5. 部署服务端（harness 一并发布），在真机上拍一张小票验收：卡片显示行程，确认后 Journey 里挂在对应 plan 下面。

## 8. 不做

- 本地根据时间猜 plan（没有 AI 时的自动挂）。手动表单已经有选择器。
- 给 `<plans>` 加 id。
- 回来后让模型自动挂（上下文里没有标题）。
- 改已入账消费的 plan（「改一下」仍然生成新卡；已入账的在消费详情里改）。

## 9. 待定

- 无。与总 spec 无冲突。
