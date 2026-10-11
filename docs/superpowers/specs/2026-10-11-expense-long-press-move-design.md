# 消费行长按：预览、菜单与移到其他账本

日期：2026-10-11
画板：https://claude.ai/artifact/UvTAf8N1Y8eKAjGVDJFm6A

## 背景

账本列表里的消费行已有长按菜单（`LedgerRowActions.swift` 的 `expenseMenu`），只有「编辑 / 在地图上显示 / 删除」，预览是系统默认的整行浮起。记错账本的消费现在只能删掉重记。

已确定：

- 预览用小详情卡（画板 B）。
- 菜单加「复制一笔」「移到其他账本…」「查看小票」，不加分享。
- 移动一次做全：成员对不上时也能移，不在目标账本的人默认加为同行。

依赖：小票图片已按内容寻址存储（`receipt-blobs-v1`，`receiptPage` 引用 `Blobs/<sha256>`），移动小票不需要复制文件。`2026-10-11-receipt-reader-design.md` 会改 `ReceiptStore` 和 `receiptInput`；本设计只读写 `receipt`、`receiptPage` 两张表，实施时以当时 main 上的代码为准。

## 范围

只改 `LedgerViewController` 里的消费行（`.expense` 和 `.linked`）。月视图、地图、聊天里出现的消费不在这次范围内。还款行（`transfer`）的菜单不变。

## 一、预览

- `contextMenuConfigurationForItemsAt` 对消费行返回带 `previewProvider` 的配置：一个承载 `ExpensePreviewCard` 的 `UIHostingController`，`preferredContentSize` 由卡片内容决定，宽度等于列表内容宽。
- `willPerformPreviewActionForMenuWith` 里打开消费详情，和点行的行为一致。
- 卡片数据用现有的 `ExpenseDetail`，在 `previewProvider` 里同步读一次。读不到（刚被删）时返回 `nil`，退回系统默认预览。

卡片内容，自上而下：

| 行 | 内容 | 何时显示 |
|---|---|---|
| 头部 | 分类图标块、商户名、「分类 · 日期 时间」 | 总是 |
| 金额 | 原币金额；币种与账本结算币种不同且有汇率时，后面跟「≈ 结算币种金额」 | 总是 |
| 付款 | 付款人；单人付款且有卡信息时带卡组织和尾号 | 总是 |
| 分摊 | 人名列表和每人金额；超过 3 人写「N 人」 | 参与者多于 1 人 |
| 地点 | 地点名，没有名字时用地址 | 有地点 |
| 小票 | 「N 张」 | 有小票 |

样式按 design-system：`cardBackground`、`Spacing.radius`、金额用圆体等宽数字。

## 二、菜单

| 动作 | 图标（`MusubiIcon`） | 出现条件 | 只读账本 |
|---|---|---|---|
| Edit | `pencil` | 总是 | 置灰 |
| Duplicate | `doc.on.doc` | 总是 | 置灰 |
| Move to Ledger… | `folder` | 存在至少一个可移入的账本 | 置灰 |
| Show on Map | `map` | 有地点 | 可用 |
| View Receipt | `receipt` | 有小票 | 可用 |
| Delete | `trash` | 总是 | 置灰 |

分组：前三项一组，地图和小票一组，删除单独一组。三个图标都已有映射，不需要新画。

- **Duplicate**：取 `editableExpense(id:)` 的草稿，`occurredAt` 改成现在，`endsAt`、`planId` 清空，用 `ExpenseForm.present(from:ledger:draft:)` 打开新建表单。不带小票。
- **View Receipt**：`expenseReceipts(expenseId:)` 的第一张，用现有的 `ReceiptPreview` 全屏展示。

## 三、移到其他账本

### 落地方式

移动 = 在目标账本新建一笔（新 id）并软删除原来那笔，在同一个 `syncWrite` 事务里完成。

不直接改 `expense.ledgerId`：同步动作按账本分发，原账本里不在目标账本的成员收不到「它走了」，这笔会一直留在他们那里。

### 存储层

新文件 `Packages/LedgerKit/Sources/LedgerPersistence/ExpenseMove.swift`。

```swift
public struct MoveTarget: Hashable, Sendable, Identifiable {
    public var ledger: Ledger
    public var memberCount: Int
    public var missingNames: [String]
    public var needsRate: Bool
    public var blocked: MoveBlock?
}

public enum MoveBlock: Hashable, Sendable { case completed, readOnly, ambiguousName(String) }

public struct MovePlan: Hashable, Sendable {
    public struct Person: Hashable, Sendable, Identifiable {
        public var id: EntityID
        public var name: String
        public var pays: Bool
        public var shares: Bool
        public var isInTarget: Bool
        public var canLeaveOut: Bool
    }
    public var target: Ledger
    public var people: [Person]
    public var settlementEstimate: Money?
    public var unlinkedPlanTitle: String?
    public var isOutsideTripDates: Bool
    public var needsConfirmation: Bool
}

public struct MovedExpense: Hashable, Sendable {
    public var previousId: EntityID
    public var newId: EntityID
}

extension LedgerStore {
    public func moveTargets(expenseId: EntityID) throws -> [MoveTarget]
    public func movePlan(expenseId: EntityID, to ledgerId: EntityID) throws -> MovePlan
    public func moveExpense(id: EntityID, to ledgerId: EntityID, leavingOut: Set<EntityID> = []) throws -> MovedExpense
    public func undoMove(_ moved: MovedExpense) throws
}
```

`people[].id` 是原账本里的参与者 id，`leavingOut` 传的也是它。

### 成员匹配

对这笔消费涉及的每个人（付款人和分摊人），按顺序：

1. **按账号**：原参与者有 `Member` 行时，找目标账本里 `actorId` 相同的成员，取其参与者。
2. **按名字**：否则（同行，或有账号但没加入目标账本）在目标账本的未删除参与者里按名字不区分大小写匹配。恰好一个 → 对上。
3. **对不上**：没有同名的人 → 加为目标账本的同行，名字沿用。
4. **重名**：目标账本里有两个以上同名的人 → 这个账本不能作为目标（`MoveBlock.ambiguousName`），列表里置灰并说明。

第 2、3 步复用现有的 `resolveNewGuests`：对不上的人放进草稿的 `newGuests`，由它完成按名匹配或新建同行。有账号的人这样加进去只是同行，不会成为成员。

### 「不算他」

`canLeaveOut` 为真需要同时满足：

- 这个人不在目标账本里；
- 没有付款；
- 在所有他参与的行里都是按权重分（`exactMinor` 为空）；
- 去掉他之后每一行仍至少剩一个分摊人。

去掉后其余人按原权重重新分。默认不去掉任何人。

### `moveExpense` 的步骤

1. 校验：消费存在且未删除；目标不是原账本；两个账本都不是只读（`isLedgerReadOnly`）；目标通过 `requireOpenLedgerForNewEntry`。
2. 取 `storedDraft`，改成目标账本的草稿：`ledgerId` 换成目标；付款人和分摊人换成匹配到的参与者 id；对不上的人进 `newGuests`；`leavingOut` 里的人从分摊中去掉；`planId` 清空。商户、备注、分类、时间、时区、币种、原币金额、坐标、税额、来源都不变。
3. `insertExpense` 建新消费。
4. 地点：原消费有 `placeId` 时，在目标账本按 `provider` + `providerId` 找同一地点，找不到就复制一行（新 id，`ledgerId` 为目标），把新消费的 `placeId`、`placeQuery` 指过去，并登记 `place` 的同步。
5. 小票：对原消费的每张小票，在目标账本建一条新的 `receipt`（新 id，`createdAt` 沿用，`expenseId` 指向新消费），复制它的 `receiptPage` 行（哈希不变），登记 `receipt` 的同步。原小票留在被删除的原消费上。
6. 按 `deleteExpense` 的做法软删除原消费。

`undoMove`：软删除新消费，再 `restoreExpense(previousId)`。移动时加进目标账本的同行和地点保留，新建的小票记录留在被删除的新消费上。

### 币种

金额和币种原样保留，不需要用户选择。`settlementEstimate` 在目标账本有这个币种的汇率时给出折算值，只用于确认页展示。移动完成后，如果目标账本缺这个币种的汇率，调用现有的 `ExpenseRateCompletion.ensure` 让用户补。

### 小票原图的归属

移动后原小票和新小票引用同一个原图。`receiptOriginals()` 目前把共用文件算在最早创建的小票上，这会让「存储空间」把它显示在原账本名下。改成：在引用同一文件的小票里，优先选所属消费未被删除的那张，再按创建时间。

### 已知的行为

- 新消费的「记录时间」和记录人是移动发生的时间和操作者，不是原来的。
- 聊天里由 AI 提议并已记账的卡片仍指向原消费，点开会看到「已删除」。这次不处理。

## 四、界面

入口：菜单的「Move to Ledger…」打开一张 sheet（`MoveExpenseSheet`，SwiftUI），不做子菜单。

**选账本**

- 顶部一张摘要卡：分类图标块、商户名、「现在在〈原账本〉· N 人分摊」、金额。
- 「进行中」分组：除原账本外未完成的账本。每行：图标块（旅行用朱色，非旅行用金色）、名称、「日期范围 · 结算币种 · N 人」，右侧状态：
  - 成员都在且币种相同：matcha 色「成员都在」。
  - 否则：次要文字「〈名字〉不在」或「N 人不在」，币种不同时追加「· 币种不同」。
- 被挡住的账本置灰不可点，副标题写原因：只读、已完成、目标里有重名的人。已完成的账本放在单独的「已完成」分组。

**点一个账本之后**

- `needsConfirmation` 为假（所有人都在目标账本、没有行程关联、日期在目标旅行范围内）：直接移动，关闭 sheet。
- 否则推入确认页：
  - 成员：每人一行，在目标账本的显示「在账本里」；不在的显示「不在这个账本」，下面一对小号胶囊按钮，左 `.neutral`「不算〈名字〉」，右 `.tint`「加为同行」，默认选中后者。`canLeaveOut` 为假时不显示这对按钮，只写「会加为同行」。
  - 金额：币种与目标结算币种不同时显示「保留原币」和折算估值。
  - 其他：行程关联会解除（写出行程标题）；日期不在目标旅行的日期范围内；小票、地点、备注一起移过去。只列出适用的行。
  - 底部全宽按钮「移到〈账本名〉」，`.glassProminent` + `.controlSize(.large)`。

**完成后**

- 回到原账本列表，这一行按现有的删除动画消失。
- Toast「Moved to “〈账本名〉”」，带撤销，撤销调用 `undoMove`。
- 失败时用 `NetworkFailure.message(error)` 弹窗，和删除失败的做法一致。

## 五、文件

| 文件 | 改动 |
|---|---|
| `Packages/LedgerKit/Sources/LedgerPersistence/ExpenseMove.swift` | 新增：上面的类型和四个方法 |
| `Packages/LedgerKit/Sources/LedgerPersistence/StorageUsage.swift` | `receiptOriginals()` 的归属规则 |
| `App/Sources/Features/Expense/ExpensePreviewCard.swift` | 新增：预览卡 |
| `App/Sources/Features/Expense/Move/MoveExpenseSheet.swift` | 新增：选账本 |
| `App/Sources/Features/Expense/Move/MoveExpenseConfirmView.swift` | 新增：确认页 |
| `App/Sources/Screen/Ledger/LedgerRowActions.swift` | 菜单新增三项；`duplicateExpense`、`showReceipt`、`moveExpense` |
| `App/Sources/Screen/Ledger/LedgerViewController.swift` | 预览配置和点预览进详情 |
| `App/Resources/Localizable.xcstrings`、LedgerKit 的 String Catalog | 新文案，英文为源，补 zh-Hans 和 ja |

## 六、测试

`LedgerPersistenceTests`，新文件 `ExpenseMoveTests.swift`：

- 成员都在：移动后新消费在目标账本，付款人和分摊人是目标账本的参与者；原消费被软删除；两个账本的结算各自正确。
- 按账号匹配：同一个人在两个账本里名字不同也能对上。
- 按名字匹配同行；没有同名时在目标账本新建同行。
- 目标账本有重名：`moveTargets` 标为 `ambiguousName`，`moveExpense` 抛错。
- 「不算他」：按权重分的人去掉后其余人重新分，总额不变；付了钱的人、按固定金额分的人、某一行唯一的分摊人 `canLeaveOut` 为假，强行传入时抛错。
- 行程关联被清空；`unlinkedPlanTitle` 给出标题。
- 地点：目标已有同一地点时复用，没有时复制。
- 小票：新小票在目标账本、指向新消费，图片读得到，`Blobs` 里没有多出文件。
- 撤销：原消费恢复，新消费被软删除，原账本结算回到移动前。
- 拒绝：目标已完成、任一账本只读、目标等于原账本。
- 同步：一次移动产生的动作分别落在两个账本名下。
- `receiptOriginals()`：移动后原图算在目标账本的小票上。

界面在模拟器里按 `verify-app` 走一遍：长按预览、点预览进详情、三个新菜单项、直接移动、确认页两种选择、撤销。

跑 `scripts/check-l10n.sh --sync` 直到 `l10n ok`。

## 实现时的调整

- 选账本那一行不提示「币种不同」，改成只在目标账本缺这个币种的汇率时提示「没有 JPY 汇率」（`MoveTarget.needsRate`）。在模拟器里看到的情况是：原账本本来就用 CNY 结算、记的是 JPY，所有目标账本都被标成「币种不同」，没有信息量还把文字挤断了。确认页的「保留原币」不变。
- 目标账本行用现有的账本封面图（`LedgerCovers`），没有另画朱色/金色图标块，和首页、付费墙里的账本行一致。
- 预览卡的分摊行：两人以内逐个列出金额；三人以上且均分写「N 人 · 每人 ¥x」，不均分只写「N 人」。
- 预览卡不放行内图标，四行都是「标题 + 值」。
- 确认页里「小票和地点会一起移过去」只在这笔消费有小票或地点时出现，备注不单独提。
