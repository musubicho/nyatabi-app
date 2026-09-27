# 会话 Scope 与 AI 建账本 Spec

日期：2026-09-27。状态：设计已确认，已按代码审查修订，待实现。
上游：[Agent Chat Spec](2026-09-23-agent-chat-design.md)、[Agent 记账卡片 Spec](2026-09-23-agent-expense-proposal-design.md)、[本地数据模型 Spec](2026-09-23-local-schema-design.md)。
讨论稿：Claude Docs「会话 Scope 与 AI 建账本设计」（https://claude.ai/artifact/9rLQaBfBcnKi8JzNs4HQHV）。
视觉稿：Design 画布「AI 建账本 · 会话 scope 新 UI」一行（https://claude.ai/artifact/1UsRkgDLXJTUJLUHnnw6Zo）。

## 1. 决策

| 问题 | 结论 |
| --- | --- |
| 会话 scope 能否中途改变 | 不能。scope 在会话创建时固定；变的是数据，每轮重建上下文 |
| 首屏输入发到哪里 | 首屏有自己的全局会话（scope `home`），不属于任何账本；跨账本动作靠工具参数，不切换 scope |
| 会话之间怎么共享信息 | 会话可引用另一个会话；引用方每轮拿到被引用会话的只读摘录，只展开一层 |
| App 怎么知道「我是谁」 | 第一次建账本时在对话里问一次，存为全局身份；老用户从最近账本里的自己静默迁移 |
| 账本字段 | 名称、币种之外加成员列表、描述、起止日期；表单和 AI 建账本卡片用同一套 |
| 实现方式 | Scope provider：`ChatSession` 接收 `ChatScope`，scope 提供上下文、工具、标题 |

每个 scope 目前只有一个会话。本期的引用只有一种：从首屏建出的账本，其会话引用首屏会话。引用记在会话上，不是一条消息（见 §2）。

## 2. 数据（迁移 v10）

### conversation 重建

SQLite 不能改列的可空性，用「建新表 → 复制 → 删旧表 → 改名」。新表完整列与约束：

| 列 | 定义 |
| --- | --- |
| `id` | `TEXT PRIMARY KEY` |
| `ledgerId` | `TEXT REFERENCES ledger(id) ON DELETE CASCADE`，可空 |
| `scope` | `TEXT NOT NULL`，`home` / `ledger`；`CHECK ((scope = 'ledger') = (ledgerId IS NOT NULL))` |
| `referenceConversationId` | `TEXT REFERENCES conversation(id) ON DELETE SET NULL`，可空 |
| `referenceUntil` | `DATETIME`，可空；摘录只取此刻之前的消息 |
| `agentHistoryVersion` | `INTEGER NOT NULL DEFAULT 0`（保留现有列，`importAgentHistory` 依赖它） |
| `createdAt` / `updatedAt` | `DATETIME NOT NULL` |

- 索引：`conversation(ledgerId)`；`UNIQUE conversation(scope) WHERE scope = 'home'`；`UNIQUE conversation(ledgerId) WHERE scope = 'ledger'`。
- 复制时已有行一律 `scope = 'ledger'`。同一账本可能已有多行会话：建唯一索引前，把较旧会话的 `message`、`agentRun` 改指向该账本最新的会话，删除这几个会话（含最新）的全部 `agentTranscript` 行并把最新会话 `agentHistoryVersion` 置 0（下次运行从消息完整重新导入，避免 `(conversationId, sequence)` 冲突），再删除较旧的会话行。只有一个会话的账本不受影响。
- `message.conversationId`、`agentRun.conversationId`、`agentTranscript.conversationId` 都引用 `conversation(id)`：迁移在 GRDB 延迟外键检查下执行，结束前 `PRAGMA foreign_key_check` 必须为空。`AppServices` 用 `try!` 打开数据库，迁移失败即启动崩溃，因此必须有 v9 → v10 的真实数据测试（见 §6）。
- 新建会话一律 `agentHistoryVersion = 1`，不走旧消息导入。

### 其他表

| 表 | 变更 |
| --- | --- |
| `message` | 新增 `targetLedgerId TEXT REFERENCES ledger(id) ON DELETE SET NULL`：首屏记账卡片的目标账本，卡片上改选后写回，重启后保持 |
| `ledger` | 新增 `note TEXT`、`startsOn TEXT`、`endsOn TEXT`（`yyyy-MM-dd`，不存时刻） |
| `profile`（新表） | `actorId TEXT PRIMARY KEY`、`displayName TEXT NOT NULL`、`updatedAt DATETIME NOT NULL` |

- `profile` 回填不在迁移里做（迁移拿不到 `actorId`）：`LedgerStore.init` 迁移完成后，若 `profile` 为空，取最新未删除账本的 `member` 关联的 `participant.name` 写入（只有 `createLedger` 会插 `member`，所以都是本机用户）；没有账本则不写。
- `MessageKind` 新增 `ledgerProposal`。
- `Ledger` 实体加 `note`、`startsOn`、`endsOn`（`String?`）；`Conversation` 的 `ledgerId` 改为 `UUID?`，新增 `scope`、`referenceConversationId`、`referenceUntil`。

## 3. 存储层

### API

- `openConversation(scope: ConversationScope) -> Conversation`：`.home` 全局唯一；`.ledger(id)` 每账本唯一。原 `openConversation(ledgerId:)` 改为调用它。
- `createLedger(name:type:currency:settlementCurrency:note:startsOn:endsOn:members:myName:)`：`type`、`settlementCurrency`、`note`、日期、`members` 都有默认值，现有调用点不必改动。「我」的名字：传了 `myName` 就用它（`profile` 为空时同时写入）；否则取 `profile`；都没有抛 `LedgerInputError.unknownMe`。`members` 中与「我」同名（不区分大小写、去空白）的项跳过，重复名字只加一次。日期非法或 `startsOn > endsOn` 抛 `LedgerInputError.invalidDates`。
- `profile() -> Profile?`、`setProfileName(_:)`：去首尾空白，空名拒绝。
- `LedgerInputError` 改为 public，并补 `unknownMe`、`invalidDates`；`ProposalError` 补 `unknownLedger`、`ambiguousLedger`、`ledgerUnavailable`。
- `referenceExcerpt(conversationId:until:) -> String?`：取该会话 `until` 之前最近 20 条 `status = complete` 且文字非空的 user / assistant 消息（排除卡片载荷），按时间正序拼接，截断到 4,000 字符；不展开它自己的引用。

### 工具执行（`performProposal`）

- `cardTools` 加入 `propose_ledger`；按会话 `scope` 分支，`ledger` scope 行为不变。
- **首屏 `propose_expense`**：从参数 `ledger`（账本名）解析目标——只在进行中（未删除、未归档）账本里按名称精确匹配，不区分大小写。0 个匹配返回工具错误 `unknownLedger`，多个匹配返回 `ambiguousLedger`，让模型追问用户；解析成功后按该账本成员校验付款人与分摊人，名字不在该账本同样返回工具错误。成功时写入卡片，`targetLedgerId` = 解析结果。
- **`propose_ledger`**：校验名称非空、日期合法、币种为三位代码；成员名去重；写入 `ledgerProposal` 卡片。
- `resumeAgentRun` 走同一路径，因此恢复运行也遵守以上分支。
- `agentProposalContext` 纳入 `ledgerProposal`，并在记账卡片上带出目标账本，让模型知道已发生什么。

### 接受卡片

- `acceptProposal(messageId:…)`：目标账本 = `ledger` scope 时会话账本；`home` scope 时卡片的 `targetLedgerId`，必须存在、未删除、未归档，否则抛 `ledgerUnavailable`。卡片改选账本后若付款人或分摊人不在新账本，确认抛 `unknownMember`，卡片显示「X 不在 冲绳 2026.10」并禁用确认。
- `acceptLedgerProposal(messageId:myName:) -> Ledger`：只能接受一次；`profile` 为空时要求 `myName` 并在同一事务写入；同时创建新账本的 `ledger` 会话，`referenceConversationId` = 首屏会话，`referenceUntil` = 接受时刻。

## 4. Message engine

`ChatScope`（App 层）：`.home`、`.ledger(Ledger)`。每个 scope 提供 `title`、`subtitle`、`tools`、`context(store:)`。上下文拼装的纯逻辑放 `LedgerPersistence`，App 层只组合；`AgentPersistence.ledgerAgentTools()` 改为按 scope 返回工具。

| | 首屏 scope | 账本 scope |
| --- | --- | --- |
| 身份 | 「我」的名字，或「还不知道」 | 该账本里「我」对应的成员 |
| 账本信息 | 进行中账本摘要：名称、日期、成员、我的余额、描述 | 当前账本全量（现状）+ 描述、起止日期 |
| 默认目标 | 「记到」chip 选中的账本（可为空） | — |
| 引用摘录 | — | 会话有 `referenceConversationId` 时注入 |
| 工具 | `propose_ledger`、`propose_expense`（首屏变体） | `propose_expense`、`propose_repayment`（不变） |

- `propose_ledger` 参数：`name`、`note?`、`members[]`、`currency`、`settlementCurrency?`、`startsOn?`、`endsOn?`、`myName?`。提示词：身份未知时先问称呼并放进 `myName`；`members` 不含「我」。
- 首屏 `propose_expense` 用独立 schema：`ExpenseProposal.homeInputSchema` = 现有 schema 加必填 `ledger`（现有 schema 为 `additionalProperties: false`，不能直接塞参数）。解析时读 `ledger`，其余字段按原结构解码。
- 引用摘录作为独立段落追加到 system prompt 尾部：「以下是被引用的对话，只读，仅供参考」。
- 工具运行中的状态文案按工具区分：`propose_ledger` 为「正在生成新账本卡片…」。

## 5. UI

- **统一聊天页**：`ChatViewController` 以 `ChatScope` 初始化。首屏标题「Musubicho」、副标题「首屏对话 · 所有账本」；账本页标题为账本名。所有依赖账本的操作（卡片预览、确认记账、还款成员、地点搜索、打开消费详情）一律使用**卡片的目标账本**，不再读 `ChatSession.ledger`。
- **首屏发送**：打开首屏会话，「记到」chip 的账本作为默认目标注入上下文。没有任何账本时也显示首屏输入栏（此时没有「记到」chip），这正是第一次问称呼、AI 建账本的入口。首屏的拍照 / 相册仍进入目标账本页（不变）。
- **新建账本卡片**：名称、描述、成员 chip（「我」固定高亮、不可删）、记账 / 结算币种、起止日期；按钮「改一下」「创建账本」。「改一下」聚焦输入栏并预填「改一下：」，模型重新调用 `propose_ledger`，旧卡片显示为「已被新卡片取代」。确认后折叠为「已创建 X · 打开账本 ›」，并尝试拉取一次汇率（失败不阻塞）。
- **首屏记账卡片**：顶部 chip「记到 X ▾」可在确认前改选进行中的账本，改选写回 `targetLedgerId`；成员不匹配时如 §3 提示并禁用确认。
- **账本会话引用**：会话顶部显示引用 pill「↩ 引用 首屏对话 · 日期 ›」（由会话字段渲染，不是一条消息），点击打开首屏会话。
- **手动建账本表单**：名称、描述、成员（chip + 添加）、记账 / 结算币种、起止日期；「你的名字」仅在 `profile` 为空时出现。
- **设置**：AI 设置页增加「我的名字」一行，可修改。

## 6. 测试（LedgerKit，先写测试）

- 迁移：用 `migrate(upTo: "v9")` 构造真实数据（多个账本、会话、消息、agentRun、agentTranscript，含同一账本多会话）后升到 v10：数据完整、`scope = ledger`、同账本会话已合并、`agentHistoryVersion` 保留、外键检查为空、唯一索引生效。
- `profile` 回填：有账本时取最新账本的本机成员名；没有账本时为空；已有 `profile` 不覆盖。
- `openConversation(scope: .home)` 多次调用返回同一会话，`agentHistoryVersion = 1`；`.ledger` 行为不变。
- `createLedger`：成员、描述、日期、`type` 写入；「我」自动加入且不重复（大小写不敏感）；`myName` 覆盖与 `profile` 回退；无身份报 `unknownMe`；非法日期报 `invalidDates`；现有调用点编译不变。
- `performProposal` 首屏分支：账本名 0 个 / 多个匹配返回对应工具错误；成员不在目标账本返回错误；成功时 `targetLedgerId` 正确；`propose_ledger` 写入 `ledgerProposal`；账本 scope 调首屏工具被拒。
- `acceptLedgerProposal`：只生效一次；身份未知时写入 `profile`；新账本会话带 `referenceConversationId` 与 `referenceUntil`。
- 首屏 `acceptProposal`：写入 `targetLedgerId` 指定账本；目标已删除或已归档时报 `ledgerUnavailable`；改选到成员不匹配的账本时报 `unknownMember`。
- `referenceExcerpt`：只取 `until` 之前的消息；排除卡片、失败、流式中的消息；20 条 / 4,000 字截断；不展开二级引用。
- 两个 scope 的上下文各自包含第 4 节表中的内容；原账本内跨账本防护测试保持通过。

UI 用模拟器截图与真机验收。

## 7. 不在本期

- 一个 scope 下多个会话（话题线程）。
- 手动引用会话的 UI（如 @ 某个对话）；引用只在建账本时自动产生。
- 临时成员的在场日期。
- 账本类型选择（仍默认旅行，调试数据可传 `type`）。
- 招财猫作为聊天头像（视觉稿中出现，列为后续）。
- 首屏拍照进入首屏会话。

## 8. 待定

- 修改「我的名字」是否同步到进行中账本里的自己：本期不同步。
