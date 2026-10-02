# 请客

日期：2026-10-03

## 目标

「这顿小周请」「饮料我请」「AA，但小林那份我出」「小周请客，我先刷的卡」都能一句话交给 AI 记对，也能在记一笔表单里手动记，卡片和流水显示「小周请客」，而不是「1 人」或「个人」。

现状：
- 数据层已能表达。`lineConsumer.weight = 0` 表示在场但不承担（local-schema spec 2.3，`ExpenseBuilderTests.treatLeavesOthersAtZero`）。
- 没有入口写 weight 0：表单没有，`ExpenseProposal` 也没有 weight 字段。所以现在的请客只能记成「分摊人只有付款人」，跟个人消费分不开。
- 提示词只有「我买单 / 我先付只改付款人」（`Packages/Harness/src/tools/definitions.ts:267`），没有请客规则。
- `ExpenseFormView` 保存单行消费时把 weight 全部重置为 1（`ExpenseFormView.swift:422`），AI 记下的 0 或 2 一经编辑就会丢失。

设计画布：https://claude.ai/artifact/G7CAdV9vY6LMj8spKNXoxX

## 决定

| 项 | 决定 |
|---|---|
| 被请的人 | 记成分摊人，weight 0。不新增字段，也不新增同步实体 |
| 请客模型 | 一个请客的人 + 被请的人（默认是其他所有人）。整单请客、部分请客、替人出都用这一个模型 |
| 请客的人和付款人 | 分开。请客的人不一定是付款人 |
| 表单入口 | 「均分 / 按金额 / 请客」三段放进分摊卡片顶部；删掉「更多」里的「分摊方式」卡片 |
| 金额头部 | 数字前面放币种符号，数字带千分位；右侧是文字按钮 `JPY ⌄`，替换原来左侧的 flat chip |

## 1. 数据

一行（`splitRule = weighted`）的请客由 `by`（请客的人）和 `for`（被请的人）决定：

| 角色 | weight |
|---|---|
| `by` | 1 + `for` 的人数 |
| `for` 里的人 | 0 |
| 其他在场的人 | 1 |

- 约束：`by` 必须在场；`for` 是在场的人去掉 `by` 之后的非空子集，不写时默认全部。
- 映射：

  | 说法 | 写法 |
  |---|---|
  | 整单请客 | `for` = 其他所有人，例如 4:0:0:0 |
  | 「小林那份我出」 | `by` = 我，`for` = 小林，结果是 2:0:1:1 |
  | 部分请客（饮料我请） | 拆成多行 items，只在饮料那一行写 `treat` |

- `proportional` 行（税、服务费）照旧，按 item 承担小计分配，所以整单请客时这些行也自然全部归 `by`。
- 余额与 journal 不变，只靠 `ExpenseBuilder` 现有的 weighted 分配。

## 2. 判定与显示

只看数据判定，不存「这是请客」的标记。

**行级**（卡片与详情）：
- 没有 weight 0 的人 → 普通分摊。
- 只有一个承担人，并且有 weight 0 的人 → 「X 请客 · N 人」，N 是在场人数。
- 一个人的 weight 等于 1 + 零 weight 的人数，其他承担人都是 1 → 「N 人分摊 · X 出 Y 那份」。
- 其他 weight 组合 → 「N 人分摊」。

**消费级**（流水、Journey、地图卡片）：
- `Queries` 增加 `presentCount`，统计所有 `lineConsumer`，包括 weight 0。现有 `consumerCount` 仍然只数承担人。
- `consumerCount == 1 && presentCount > 1` → 整单请客，请客的人就是唯一的承担人。
- 其他情况沿用现在的文案，人数改用 `presentCount`。

| 位置 | 整单请客 | 部分请客 / 替人出 | 个人消费 |
|---|---|---|---|
| AI 卡片「分摊」 | 小周请客 · 4 人 | 按行显示；替人出显示「4 人分摊 · 我出小林那份」 | 不变 |
| 流水行 `LedgerCells` | 小周请客 · 4 人 | 我付款 · 4 人分摊 | 不变 |
| Journey `JourneyCells` | 小周请客 | 4 人分摊 | 不变 |
| 地图卡片 `MapPreviewCard` | 小周请客 · 4 人 | N 人分摊 | 不变 |
| 详情页分摊区 | 被请的人副标题写「被请」，金额 ¥0 | 同左 | 不变 |

- 统计（`StatsStore`）不改，仍然按承担人计。整单请客算请客的人的个人支出。

## 3. AI

**格式**：`expenseSchema` 在顶层和 item 上各加一个可选的 `treat` 字段：

```json
"treat": { "by": "小周", "for": ["小林"] }
```

- `by`：请客的人。`for`：被请的人，省略表示这一行的其他所有人。
- 校验（`validate.ts` 和 `ExpenseProposal.draft` 两边都做）：
  - 不能和 `shares` 同时出现。
  - `by` 和 `for` 都必须在这一行的 consumers 里（显式写的或默认同行人）。
  - `for` 不能包含 `by`，不能为空数组。
  - 违反时抛 `ProposalError`，并新增 failure code。
- 删掉讨论阶段提过的 `treated_by` / `covers`，统一用 `treat`。
- `ProposalPreview.Line` 增加 treat 信息，`ProposalCardView.shortSplit` 和明细按第 2 节显示。

**提示词**（`definitions.ts` 第 267 行旁边）：
- 「X 请 / X 请客 / 算 X 的 / X 买单请大家」→ `treat.by = X`。payer 是实际付钱的人，没说就是 X。
- 「我买单 / 我先付」仍然只改 payer，不算请客。
- 「Y 那份 X 出」→ `treat: {by: X, for: [Y]}`。
- 被请的人必须列进 consumers。在场的人不清楚时，沿用现有的「大家」规则，或者追问。
- 一行里有两个人各请不同的人时，改用 `shares`。

**eval**：新建 `Packages/Harness/evals/treat.ts`，结构参照 `guests.ts`：

| 用例 | 输入 | 期望 |
|---|---|---|
| whole | 鳥貴族 9600，这顿小周请 | payer 小周，treat.by 小周，不写 for |
| treater-not-payer | 小周请客，我先刷的卡 | payer 我，treat.by 小周 |
| partial-items | 居酒屋 12000，饮料 2400 我请，其他均分 | 只有饮料那行有 treat |
| cover-one | 午饭 8000 AA，小林那份我出 | treat {by 我, for [小林]} |
| treat-some | 5 人吃饭，我请小林和阿雨，其他人 AA | treat {by 我, for [小林, 阿雨]} |
| pay-not-treat | 我买单，大家 AA | 没有 treat |
| personal | 我自己买了杯咖啡 180 | 没有 treat，consumers 只有我 |

结果放 `evals/results/2026-10-xx-treat/`（summary.md + 原始 JSON），并在 `evals/README.md` 登记。

## 4. 表单（`ExpenseFormView`）

**分摊卡片**：
- 标题下面放分段控件「均分 / 按金额 / 请客」。删掉 `details` 里的「分摊方式」卡片。
- 「请客」模式：
  - 卡片标题改为「在场」，人员选择器选的是在场的人。
  - 下面加一行「请客的人」，是一个 Menu，只列在场的人。默认等于付款人；用户没有手动改过之前，会跟着付款人变。
  - 再加一行「请了谁」，是一组可多选的标签，列在场的人去掉请客的人，默认全选，至少选一个。
  - 每个头像下面显示应承担的金额（被请的人是 ¥0）。提示文字按第 2 节显示。
- 请客的人在人员选择器里被取消时，请客的人改回付款人；付款人也不在场时，改成第一个在场的人。
- 只有一个人时不显示分摊卡片，跟现在一样。

**加载已有消费**：
- 单行、weighted，并且符合第 1 节的请客形状 → 进入请客模式，还原 `by` 和 `for`。
- 其他非全 1 的 weight → 进入均分模式，但保留原 weight（见下一条）。

**weight 保留（修 bug）**：
- 加载时记下原来的 weights。
- 保存时，如果分摊方式和在场的人都没改，就沿用原 weights；金额改了也照用。
- 改了人或方式，就按新的选择重新生成。

**多行 items**：表单不编辑请客，`itemLines` 原样保存，已经能保留 weight，只需补一个测试确认。

## 5. 金额头部（`AmountHeader`，`ExpenseFormParts.swift`）

- 布局：`[符号][金额][Spacer][币种 ⌄]`，第一行的元素按基线对齐。
  - 符号：取当前语言下 `currencyCode` 对应的符号。中文界面里 JPY 是 `JP¥`、CNY 是 `¥`，跟系统格式化一致。字号约 30pt，rounded，`.secondary`。
  - 金额：46pt rounded semibold，带千分位。state 里存原始数字串，只在显示时分组；解析时忽略分隔符。
  - 币种：右侧是文字按钮 `JPY ⌄`，accent 色，是一个 Menu，没有底色。`locked`（多行 items）时不显示 chevron，颜色改成 `.secondary`。
- 第二行的 `≈ 换算` 和锁定提示不变。

## 6. 验证

- **LedgerKit**：
  - `ExpenseProposal` 的 treat 映射：整单、`for` 子集、item 级，以及与 shares 冲突、`by` 不在场、`for` 为空等报错。
  - `presentCount` 查询。
  - 请客判定函数，覆盖第 2 节的四种情况。
- **Harness**：`validate.ts` 单测；跑 `evals/treat.ts`，7 个用例全部通过后再合入。
- **App**：
  - 表单测试：编辑 2:0:1:1 的消费，只改备注后保存，weight 不变；请客模式保存出来的 weight 正确。
  - 在模拟器上（verify-app）截图：表单三种模式、AI 卡片、流水、Journey，深浅色各一张。
- **l10n**：跑 `scripts/check-l10n.sh --sync`，直到输出 `l10n ok`。新文案用英文作源，例如 `"\(name) treated · \(count)"`。

## 7. 不做

- 请客的人自己不在场（「我请你们，我没吃」）。钱的结果相同，只差显示人数。
- 同一行里两个人各请不同的人，这种情况由 AI 用 `shares` 记。
- 「每人实际消费」统计，以及按「谁一起吃了」查询。
- 在分摊卡片上另加一个「请客」开关（画布上的方案 2）。
