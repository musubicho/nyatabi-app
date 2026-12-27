# Agent 卡片流式与长任务进度

- Design: https://artideck.dev/a/Smu3q0SRSAygWH5aQR3IE
- Artboard: https://artideck.dev/a/oBReaoOGOp3WxKRd7gNjZ
- Read: adeck get --artifact document/agent-card-streaming --detail
Local artifacts · ~/git/innei-repo/accounting-ios · complete
Outcome: in progress
  document/agent-card-streaming · existing
    Source: ../../../.artideck/projects/-Users-innei-git-innei-repo-accounting-ios/artifacts/document/agent-card-streaming/doc.xml
    Bytes: 25654
  black-maple · 1 · Agent 卡片流式与长任务进度 · chars: 209
  purple-jar · 2 · 已定 · chars: 377
  free-ferry · 2 · 现状 · chars: 0
  noble-sage · 3 · 事件链路 · chars: 519
  lucky-horse · 3 · 问题 1：卡片在数据填满前就开始显示 · chars: 431
  snowy-tent · 3 · 问题 2：code mode 完全不流式 · chars: 241
  stony-jar · 3 · 问题 3：长任务的等待过程几乎没有信息 · chars: 585
  civil-tent · 2 · 设计 · chars: 0
  smooth-otter · 3 · A. 卡片出现的门槛 · chars: 641
  civil-crane · 3 · B. code mode 的卡片流式 · chars: 1545
  loud-spoon · 3 · C. 长任务的工作状态 · chars: 703
  funny-summit · 3 · D. 等待状态的样式 · chars: 1034
  beige-badge · 2 · 兼容性 · chars: 238
  witty-prairie · 2 · 验证 · chars: 190
  navy-bear · 2 · 实现结论 · chars: 1141

Deliverables · none

Markdown
  # Agent 卡片流式与长任务进度 {#black-maple}
  
  切到 code mode 以后，提案卡片不再流式显示；而在 classic mode 下，卡片的流式本来就开始得太早，会先出现一张空白卡。同时 code mode 的单个脚本可以跑很久，等待时界面上只有一行 “Running code…”。这份文档整理现状和改法，需要你拍板的地方用选项列出。界面示意见 [artboard/agent-card-streaming](ryugi:artboard/agent-card-streaming)。
  
  ## 已定 {#purple-jar}
  
  - **首帧门槛**放在 Harness：每个卡片工具声明首帧必须有的字段，没到门槛不发 draft；classic 和 code mode 共用。客户端去掉 `payload == nil` 建空卡的分支。
  - **code mode 卡片流式**：写脚本阶段命中 `tools.propose_` 后，用 `acorn-loose` 解析 AST 读字面量字段；执行到调用时用完整参数补一次 draft，再提交。
  - **执行中的步骤**：单行显示（当前步骤 + 第几步 + 计时），可展开成步骤列表；内层调用补发 `tool_end`。
  - **不给脚本加 **`progress()`：步骤只取自 Harness 能看到的调用，文案可控、已本地化。
  - **回复结束后步骤消失**：不落库，没有迁移。
  - **等待状态样式**：文字放进三点输入气泡（artboard 第 2 轮选了“眉题”变形）。卡片高度从变形到提交只增不减。
  
  ## 现状 {#free-ferry}
  
  ### 事件链路 {#noble-sage}
  
  ```mermaid
  sequenceDiagram
    participant M as 模型
    participant H as Harness (session.ts / repl.ts)
    participant C as 客户端 (DeviceRunner / ChatSession)
    Note over M,C: classic mode
    M->>H: toolcall_start propose_expense
    H->>C: tool_draft arguments=null
    C->>C: 空白草稿卡（最小高度 + 跑马灯边框）
    M->>H: toolcall_delta …
    H->>C: tool_draft 修剪后的参数（每 100ms 最多一次）
    C->>C: renders() 通过才替换帧
    Note over M,C: code mode
    M->>H: toolcall_delta repl { code: "…" }
    H->>C: tool_draft name=repl
    C->>C: cardKind("repl") == nil，丢弃
    H->>H: 脚本执行 tools.propose_expense(args)
    H->>C: tool_start（内层调用，没有 tool_end）
    H->>C: commitInner 直接写入完整卡片
  ```
  
  ### 问题 1：卡片在数据填满前就开始显示 {#lucky-horse}
  
  - 模型一开始调用工具，`emitDraft` 就会发 `arguments: null`（`Packages/Harness/src/agent/session.ts:199`）。
  - 客户端收到 `payload == nil` 会立刻建一张草稿卡（`App/Sources/Features/Chat/Session/ChatSession+Draft.swift:16`）。卡片开着 `setDrafting`：最小高度 `draftMinHeight` 加跑马灯边框，里面什么都没有。这就是你看到的空白。
  - 之后的帧由 `renders()` 把关，但它只保证这一帧解码得出来、画得出来，并不要求卡片的关键信息都已到齐。比如记账卡只有 title、还没有金额时也能通过。
  - 草稿显示期间，`ChatSession.status` 返回 `.drafting`，`AgentStatusView` 对它画的是 `EmptyView()`。所以空白卡出现后，原来的状态行也没了：用户只能看到一个空框。
  
  ### 问题 2：code mode 完全不流式 {#snowy-tent}
  
  - 模型只调用 `repl` / `poll`（`Packages/Harness/src/modes/code/index.ts:10`），所以服务端发出的 draft 名字是 `repl`，`cardKind` 认不出来。
  - 真正的卡片在脚本执行到 `tools.propose_*()` 时，经 `commitInner` 一次性写入数据库（`Packages/LedgerKit/Sources/LedgerPersistence/InnerCallStore.swift`），中间没有任何草稿阶段。
  
  ### 问题 3：长任务的等待过程几乎没有信息 {#stony-jar}
  
  | 阶段 | 现在显示 | 实际在发生的事 |
  | --- | --- | --- |
  | 模型写脚本（repl 参数在流式） | 状态是 `.thinking`，而 draftTool=repl，最后显示 “Running code…” | 脚本还没开始跑，模型在写代码，最长可到 8000 字符 |
  | 脚本执行，调用内层函数 | 内层 `tool_start` 换成对应文案，例如 “Reading expenses…” | 依次调用 read_expenses、calculate、propose_* |
  | 内层调用结束、脚本在纯计算 | 停留在上一个内层调用的文案（没有内层 `tool_end`） | 脚本在跑循环，或在等下一次调用 |
  | 超过 10 秒，模型调用 poll | “Running code…” | 同一个脚本还在跑，最长约 30 秒一轮 |
  | 脚本中途提交了卡片 | 卡片直接写入会话 [推测：中途即出现在聊天里，未运行验证] | 后面的调用还在继续 |
  
  另外 `AgentStatus.tool(_:)` 的 `default` 是 “Preparing the expense…”（`App/Sources/Features/Agent/Runners/AgentRunner.swift:33`）。`propose_action`、`feedback`、`read_file`、`propose_expense_changes` 这些没有专门文案的调用，都会显示成“正在准备记账”。
  
  ## 设计 {#civil-tent}
  
  ### A. 卡片出现的门槛 {#smooth-otter}
  
  原则：**卡片第一次出现时，就要已经能看出“这是一笔什么”**。在那之前，聊天里只显示状态行（例如 “Preparing the expense…”），不出现空卡。卡片出现后，其余字段逐个补上，已经显示的内容不会再变回空。
  
  | 卡片 | 首帧必须有 | 之后逐步补齐 |
  | --- | --- | --- |
  | 记账 propose_expense | 标题 + 金额 + 币种 | 分类、付款人、分摊、地点、日期 |
  | 改账 propose_expense_changes | 第一条改动完整（目标 + 改后值） | 后续改动 |
  | 还款 propose_repayment | 付款人 + 收款人 + 金额 | 备注 |
  | 新旅行 propose_ledger | 名称 + 起止日期 | 同行人、币种 |
  | 行程 propose_plans | 第一项计划完整（日期 + 标题） | 后续计划项 |
  | 行程改动 propose_plan_changes | 第一条改动完整 | 后续改动 |
  | 预订 propose_booking | 名称 + 入住日期 | 退房、付款 |
  | 附近 search_nearby_places | 保持现有逻辑（`NearbyCard.draftCost`） | — |
  
  门槛放在哪一层：[chosen: Harness：工具声明首帧门槛，不满足就不发 draft]
  
  无论选哪一层都要同时改的两处：
  
  - `toolcall_start` 不再建空卡。状态行一直保留，直到卡片首帧出现，“Preparing …”文案就是那段时间的占位。
  - 首帧出现时用淡入加高度展开的动画，不用跑马灯空框占位；跑马灯边框只在卡片已有内容、还在补字段时保留。
  
  ### B. code mode 的卡片流式 {#civil-crane}
  
  脚本里的提案参数是 JS 对象字面量，不是 JSON，可能写成这样：
  
  ```js
  const total = rows.reduce((s, r) => s + toCents(r.amount), 0);
  await tools.propose_expense({
    title: '晚餐',
    amount: fromCents(Math.round(total / 3)),   // 计算值：写脚本时拿不到
    currency: 'JPY',
    payer: 'Innei',
    split: { kind: 'equal', members: ['Innei', 'Akira', 'Mei'] },
  });
  ```
  
  方案：[chosen: A+B：写脚本时解析字面量，执行到调用时补上完整参数]
  
  推荐方案的要点：
  
  - 在 Harness 的 `emitDraft` 里，当名字是 `repl` 时，先用字符串匹配看还没写完的代码里有没有 `tools.propose_`（没有就什么都不做）；命中后用容错的 JS 解析器 `acorn-loose` 把整段代码解析成 AST（不完整的代码也能解析），取最后一个 `tools.propose_xxx(...)` 调用的第一个参数。从 ObjectExpression 读出字面量字段：字符串、数字、布尔、数组、嵌套对象、没有插值的模板字符串，以及指向前面 `const x = '…'` 字面量的标识符（含简写 `payer,`）。函数调用、运算等计算值跳过。解析结果按 `propose_xxx` 的 schema 走 `draftArguments`，再过 A 的门槛，然后以 `tool_draft name=propose_xxx` 发出。客户端不用改。
  - 金额这类关键字段如果是计算值，写脚本阶段到不了门槛，卡片就不出现。执行到 `call()` 时，用完整参数再发一次 draft，紧接着提交。这样至少不会先出空卡、再整张跳出来。
  - 一个脚本里有多个 propose 调用时，draft 的 `index` 用内层序号，每张卡各自流式。
  
  **AST 方案的探针结果（2026-12-27，acorn-loose 8，本机 Node）**
  
  把上面那段脚本按字符截断，逐段解析：
  
  | 截到 | 耗时 | 读出的参数 |
  | --- | --- | --- |
  | `…reduce((s, r) => s` | 1.44 ms（首次） | 还没有 propose 调用 |
  | `title: '居酒屋晚餐', amou` | 0.68 ms | `{"title":"居酒屋晚餐"}` |
  | `currency: 'JPY', payer,` | 0.23 ms | `title, currency:"JPY", payer:"Innei"`（payer 由 const 解析） |
  | `members: ['Innei', 'Akira', 'M` | 0.32 ms | `members: ["Innei","Akira","M"]`（未闭合字符串给出半截值） |
  | 完整 | 0.38 ms | 除 `amount`（计算值）外全部字段 |
  
  结论：可行，单次解析不到 1.5 ms，8000 字符以内按现有 100 ms 节流重复全量解析没有压力。要补的两点：截断处那个未闭合的字符串会给出半截值，需要像 classic 的流式 JSON 一样当成“还在写”处理（`settled()` 已经挡住半截日期和时间；名字类字段按现有规则照常流式）；`acorn-loose` 是纯 JS，要打进 Harness 的 rolldown 产物，并跑一次 `test:jsc`，确认在 JavaScriptCore 里也能用。
  
  [artboard/agent-card-streaming#v-code](ryugi:artboard/agent-card-streaming#v-code) 与设计不同：一个脚本里有多个 propose 调用时只显示一张草稿卡，画脚本里第一个调用，不是每张卡各自流式。
  
  ### C. 长任务的工作状态 {#loud-spoon}
  
  能从现有信号里取出来、不需要模型额外配合的信息：
  
  1. **写脚本阶段**：扫描还没写完的代码里出现的 `tools.xxx(`，列成“接下来要做”的步骤（读取支出 → 计算 → 准备记账）。文案沿用 `AgentStatus.tool` 的映射，状态行写 “Writing a script…”，不再说 “Running code…”。
  2. **执行阶段**：内层调用补发 `tool_end`（带 ok/error 和一个简短计数，例如读到多少条支出），客户端把它们记成一个步骤列表：已完成的打勾，当前的转圈。
  3. **纯计算或 poll 阶段**：当前步骤后面显示已运行的秒数；超过 10 秒，状态行变成 “Still working…”，下面附上已完成的步骤数。
  4. **中途提交的卡片**：卡片照常出现在聊天里，步骤列表里对应一行写“已生成卡片”。
  5. 补齐缺的文案：`propose_action`、`feedback`、`read_file`、`propose_expense_changes`、`propose_backfill`；`default` 改成通用的 “Working…”。
  
  步骤怎么展示：[chosen: 单行，可展开成步骤列表]
  
  要不要给脚本一个 `progress('…')` 函数，让模型自己报阶段：[chosen: 不加]
  
  回复结束后步骤列表怎么处理：[chosen: 消失]
  
  [artboard/agent-card-streaming#v-status](ryugi:artboard/agent-card-streaming#v-status) 与设计不同：写脚本阶段只显示 “Writing a script…”，没有“接下来：…”的步骤预告。
  
  ### D. 等待状态的样式 {#funny-summit}
  
  “转圈 + 文字”这一行来自 `AgentStatusView.progress`（`App/Sources/Features/Chat/Messages/ChatStatusViews.swift`）：系统 `ProgressView` 配 subheadline 文字，和聊天里其他元素（三点输入气泡、卡片）都不搭。工具进行中（`.working`）、整理长对话（`.compacting`）、连接中断（`.reconnecting`）用的都是它，所以在这里一次换掉，不只针对卡片流式。只有 `.thinking` 用的是三点输入气泡 `TypingBubbleView`，而这个气泡在卡片首帧到达时会变形成卡片（`TypingBubbleView.morph`）。
  
  样式：[chosen: A：文字放进三点输入气泡里]（对比见 [artboard/agent-card-streaming](ryugi:artboard/agent-card-streaming) 的“状态行样式”页）
  
  > [!IMPORTANT]
  > 已定（artboard 第 2 轮选了“A × 眉题”）：等待状态的文字放进三点输入气泡里。卡片首帧到达时，气泡照旧变形成卡片，状态文字缩成卡片顶部的眉题，跟在三点后面，例如“正在准备记账…”；卡片下面的字段继续逐行补齐。参数齐、卡片提交后，眉题换成卡片类型（例如“记账建议”），三点消失。整理长对话、连接中断也用同一个气泡，不再用系统转圈。
  
  - 实现：`TypingBubbleView` 要能带文字、能变宽（还要支持多一行说明）；`AgentStatusView.progress` 删除。
  - `TypingBubbleView.morph` 变形时，把状态文字一起带到卡片的眉题位置；`ChatCardView` 增加眉题行，`setDrafting` 期间显示三点和状态文字，结束后显示卡片类型。
  - code mode 里一张卡片提交后脚本还在跑时，后续步骤仍然用气泡表示，不放进卡片的眉题。
  
  > [!WARNING]
  > 高度只增不减：从气泡变形开始，到卡片提交为止，卡片高度不能比上一帧低。变形的目标高度不能低于草稿最小高度 `ChatCardParts.draftMinHeight`；首帧内容比它矮时，保留最小高度，内容顶部对齐，下方留空给后续字段。字段补进来、内容超过最小高度后，再往下长。提交时如果最终内容比当前高度矮（例如某个预留字段最后没有出现），在按钮出现的同一个动画里一起收，不单独塌一下。
  
  ## 兼容性 {#beige-badge}
  
  - `tool_draft` 和 `tool_end` 只走 Harness 到客户端的实时事件，不进同步协议，也不落库，所以不影响老版本 App 的数据。只有 `steps-after=keep-summary` 会在消息上新增存储字段，那时要按 AGENTS.md 加迁移。
  - 云端 Agent（`CloudAgent`）和设备端走的是同一套事件；新增的内层 `tool_end`，老客户端遇到不认识的字段要能忽略。实现时需要核对 `AgentSession.swift:217` 的解码对新字段是否宽松。
  
  ## 验证 {#witty-prairie}
  
  - [ ] Harness 单测：门槛函数按卡片类型判断；AST 提取覆盖未闭合字符串、计算值、const 标识符、多个调用、注释。
  - [ ] Harness 单测：内层调用发出成对的 `tool_start`/`tool_end`。
  - [ ] 模拟器：classic 和 code 各跑一次记账，录屏确认没有空白卡，状态行一直接到卡片首帧。
  - [ ] 模拟器：跑一个长脚本（导入文件或趟次预算），确认步骤和计时都更新。
  
  ## 实现结论 {#navy-bear}
  
  [artboard/agent-card-streaming#v-status](ryugi:artboard/agent-card-streaming#v-status) [artboard/agent-card-streaming#v-eyebrow](ryugi:artboard/agent-card-streaming#v-eyebrow) [artboard/agent-card-streaming#v-code](ryugi:artboard/agent-card-streaming#v-code)
  
  与设计不同的地方：
  
  - 多个 propose 调用只显示一张草稿卡，画第一个（最先创建的）调用：客户端只有一个草稿卡位，并行多卡要改客户端结构；画第一个保证执行时不会翻回去。若希望第二张卡在写的时候就出现，这条就不对。
  - 写脚本阶段没有“接下来：读取支出 · 计算 · …”的预告：Harness 不再把半截代码发给客户端，预告要新增协议字段。若写长脚本时用户需要预告，这条就不对。
  - 新建旅行卡（LedgerProposalCard）没有类型 header，所以它的草稿没有眉题；只给记账卡补了 header。若新建旅行卡也要眉题，需要给它加 header。
  
  设计没定、实现时定下的：
  
  - 首帧门槛就用各卡片工具 schema 的 required 字段（加上 minItems），不另设字段表；现有 required 已经覆盖“已定”里的要求。
  - `toolcall_start` 仍发 `arguments: null`：客户端靠它知道正在写哪个工具、显示对应文案，只是不再据此建空卡。
  - 脚本在写的卡片在执行前面的读取步骤时继续留在屏幕上（不切回气泡），直到对应的卡片调用结束或脚本结束。
  - 步骤里的勾/叉和展开箭头用 SF Symbol（与文字同行的状态字形）。
  
  踩到的坑：
  
  - 新的气泡放进聊天 cell 后，系统按无限高度测量，空文字列让高度无解，App 直接崩溃（Content view returned an invalid size）。照 `ChatCardContentView` 的做法，测量时传高度 0 求最小尺寸，并让气泡贴住文字列。
  - 内层 `tool_end` 一律清掉草稿卡，导致脚本读完数据时卡片消失、调用卡片时再出现（终审发现）。改为只有脚本结束或卡片调用结束才清。
  - `pnpm test:jsc` 在基线上就因 JavaScriptCore 缺 `TextEncoder` 崩溃；acorn-loose 改用单独打包在 jsc 里跑用例验证。
  - 实机重试一条 403 失败的回复会报 “The same agent message or tool call has conflicting content”；新发一条消息正常。未排查，与本次改动无关的可能性大，但没有证实。
