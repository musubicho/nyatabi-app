# 01 第一次打开与被邀请的人

日期：2026-10-01。状态：待评审。
上游：[整体操作链路调整（总 spec）](../2026-10-01-app-flow-design.md) §5「第一次打开」「选日常记账」「被邀请的人」。
视觉稿：Design 画布「Musubicho 新用户流程」（https://claude.ai/artifact/XVwJWRKdVcUKJXJmzJkvFb）「目标流程」页的「⓪ 第一次打开：选用途」和「③ 被邀请的人」。

## 1. 目标

- 全新安装的人第一次打开先看到一屏：怎么称呼 + 「一起旅行 / 日常记账」。选完就进对应的首屏，不经过表单。
- 从邀请链接第一次打开的人不看这一屏，认领后直接落在那趟旅行（或账本），并知道自己以谁的身份加入了。
- 之后任何地方都不再显示「我」这个占位名。

## 2. 本子 spec 新增的决策

| 问题 | 决策 |
|---|---|
| 是否出现 | 同时满足才出现：`UserDefaults` 的 `onboarded` 为假；本机没有未删除的账本；这次启动不是由邀请链接打开。任一条件不满足就把 `onboarded` 记为真，以后不再判断。 |
| 存什么 | 只存 `onboarded`。不存用途：选日常会建出「日常」，首屏按数据排（02）；选旅行什么也不建，首屏为空就是旅行空状态。 |
| 名字 | 写进 `store.setProfileName`。欢迎屏的名字框预填已有 profile 名。 |
| 名字为空时点选项 | 选项按钮始终可点；名字为空时不继续，名字框下方出现红字「先告诉我怎么称呼你」并聚焦名字框。不用灰掉的按钮。 |
| 「日常」账本 | `createLedger(name: "日常", type: "notebook", currency: 地区币种, myName: 名字)`，无日期、一人。地区币种取 `Locale.current.currency?.identifier`，取不到用 `CNY`。 |
| 显示期间来了账本 | 欢迎屏显示时，本机出现了账本（登录恢复、同步拉取、邀请链接），欢迎屏自己关掉并记 `onboarded`。 |
| 被邀请的人的名字 | 认领成功时，profile 还没有名字就用认领的成员名写入 profile（`claim` 用该成员的名字，`claimAsNew` 用新填的名字）。 |
| 加入后的提示 | 认领成功后在账本页弹 `Toast`：「你以「小林」加入了「冲绳」」，不带撤销。 |

## 3. 现状

- 根视图直接是首屏：`App/Sources/Application/SceneDelegate.swift:10`，之后 `:15-17` 处理冷启动带来的邀请链接，`:30-38` 处理热启动的链接。没有任何欢迎或命名步骤。
- 名字只在新建账本表单最下面的「第一次使用 · 你的名字」填（`App/Sources/Screen/Ledger/CreateLedgerView.swift:178-187`），没填之前「创建」是灰的（`:280-283`）。首屏头像在没有 profile 时显示「我」（`App/Sources/Screen/Home/LedgerListViewController.swift:208-211`），设置里同样（`App/Sources/Screen/Account/ProfileView.swift:51`）。
- profile：`Packages/LedgerKit/Sources/LedgerPersistence/ProfileStore.swift:14-27` 有 `profile()`、`setProfileName`；`insertLedger` 在没有 profile 时用 `myName` 建一条（`LedgerStore.swift:63-66`）；启动时 `backfillProfile` 会从已认领成员补名字（`ProfileStore.swift:55-66`）。
- 邀请链接：`App/Sources/Screen/Share/JoinCoordinator.swift:15-37` 弹「正在加入账本…」，成功后 `popToRoot` 再推 `LedgerViewController`；失败弹「无法加入账本」。认领 sheet 由 `LedgerSyncChrome.claimIfNeeded` 在同步状态变为 active 时弹出（`App/Sources/Screen/Share/LedgerSyncChrome.swift:30-39`），内容是 `ClaimParticipantView`（`App/Sources/Screen/Share/ClaimParticipantView.swift`），成功后只回调 `onClaimed`，没有任何提示。
- 认领写库：`Packages/LedgerKit/Sources/LedgerPersistence/SyncState.swift:114-134`（`claim`、`claimAsNew`），都不碰 profile 名。

## 4. 设计

### 4.1 欢迎屏

新文件 `App/Sources/Screen/Home/WelcomeView.swift`（SwiftUI），由 `UIHostingController` 以 `.fullScreen` 弹出，`isModalInPresentation = true`。

布局（`pageBackground` 底，内容竖排，顶部留白约 96pt）：

1. 品牌字「Musubicho」（同 `BrandMark` 的字体）。
2. 一句话：「出门旅行还是日常开销，钱都帮你记好、分好。」`.secondary`。
3. 名字行：`cardBackground` 胶囊，左侧标签「怎么称呼」，右侧 `TextField("你的名字")`，44pt 高。下方错误文字（见 §2）。
4. 两个选项卡片（`Button`，整卡可点，`cardBackground`，圆角 `Spacing.radius`，32pt 图标 tile）：
   - 「一起旅行」，副标题「排行程、路上拍小票记账、回来 AA」，tile 用 `Color.accentColor`，图标 `airplane`。
   - 「日常记账」，副标题「随手记一笔，看本月花了多少；也能和同住的人 AA」，tile 用 `Color.kin`，图标 `yensign`。
5. 底部小字「两样都能用，以后随时加」，`.secondary`。

没有导航栏、没有关闭按钮。

### 4.2 选项行为

公共一步：`try store.setProfileName(name)`，失败（空名）走 §2 的红字。

- 一起旅行：记 `onboarded`，关闭欢迎屏，首屏为空，显示 02 的旅行空状态；输入框目标是「新旅行」。
- 日常记账：在同一次点击里 `createLedger`（§2），记 `onboarded`，关闭欢迎屏；首屏由 02 的规则把「日常」放到大卡片。不推进账本页，停在首屏，让用户直接在首屏输入框记第一笔。

写库失败时欢迎屏不关，在选项下方显示错误文字。

### 4.3 什么时候判断

新增 `App/Sources/Application/FirstLaunch.swift`：

```swift
enum FirstLaunch {
    static var done: Bool { get set }            // UserDefaults "onboarded"
    static func shouldShow(store: LedgerStore) -> Bool  // !done && !store.hasLiveLedger()
}
```

- `SceneDelegate.scene(_:willConnectTo:)`：拿到 `url` 后，若 `url == nil` 且 `FirstLaunch.shouldShow`，在 `makeKeyAndVisible` 之后弹欢迎屏；否则 `FirstLaunch.done = true`（有账本或带链接）。Debug 的 `-debug-open` 参数存在时不弹。
- `JoinCoordinator.join`：开始时记 `FirstLaunch.done = true`；若当前弹着欢迎屏，先 `dismiss` 再弹「正在加入…」（处理热启动时点链接）。加入失败、且本机仍没有账本时，在失败弹窗关掉后重新弹欢迎屏（`done` 改回假再判断）。
- 欢迎屏自己观察 `Ledger.filter(deletedAt == nil).fetchCount`（`ValueObservation`），大于 0 且不是自己刚建的「日常」时关掉并记 `done`。

### 4.3a 登录过的人重装

Keychain 里的 session 卸载后还在（`AccountModel.swift:13`），而登录后的同步先 `shareLocalLedgers()` 再 `restore`（`AccountModel.swift:79-84`）。如果这时先弹欢迎屏、用户选了「日常」，新建的「日常」会先被上传，旧账本再恢复回来，就多出一本「日常」。所以：

- `FirstLaunch.shouldShow` 为真且 `AccountModel.shared.isSignedIn` 时，不弹欢迎屏，首屏显示恢复状态「正在恢复你的旅行和账本…」，同时调 `relay.account()`：
  - `account.ledgerIds` 非空：等 `AccountModel.resume()` 跑完，账本出现后进正常首屏，记 `done`。
  - `ledgerIds` 为空（登录过但从没建过账本）：弹欢迎屏。
  - session 失效（`account()` 返回 nil，`resume` 会清掉 session）：弹欢迎屏。
  - 请求失败（离线等）：恢复状态换成「连不上服务器」+「重试」+「先在本机开始」；后者弹欢迎屏，选项照常，但建「日常」前不再上传（此时没有 session 以外的账本可冲突，下次 `resume` 时 `shareLocalLedgers` 照常上传，旧账本另外恢复，接受可能出现两本「日常」，用户可删）。
- 恢复状态是首屏空状态的一种（02 §4.6），不是单独页面。

### 4.4 被邀请的人

1. 冷启动带链接：§4.3 不弹欢迎屏，`JoinCoordinator` 照旧加入并推 `LedgerViewController`。
2. 认领：`ClaimParticipantView` 不改布局。`LedgerStore.claim` / `claimAsNew` 在同一个事务里，如果本机还没有 profile，或 profile 名为空，就写入 profile（`claim` 取该 participant 的 `name`，`claimAsNew` 取传入的 `name`）。已有 profile 名时不覆盖。
3. 提示：`LedgerSyncChrome` 的 `onClaimed` 回调带上认领到的成员名（`onClaimed: (String) -> Void`），`LedgerViewController` 在回调里 `Toast.show("你以「\(name)」加入了「\(ledger.name)」")`。
4. 返回首屏后按 02 的规则，这趟旅行就是大卡片；头像显示认领的名字。

`ClaimParticipantView` 的「以新成员加入」名字框已经预填 profile 名（`ClaimParticipantView.swift:61-64`），全新安装时为空，保持不变。

## 5. 文案

| 位置 | 文案 |
|---|---|
| 欢迎屏一句话 | 出门旅行还是日常开销，钱都帮你记好、分好。 |
| 名字标签 / 占位 | 怎么称呼 / 你的名字 |
| 名字为空 | 先告诉我怎么称呼你 |
| 选项 1 | 一起旅行 · 排行程、路上拍小票记账、回来 AA |
| 选项 2 | 日常记账 · 随手记一笔，看本月花了多少；也能和同住的人 AA |
| 底部 | 两样都能用，以后随时加 |
| 自动建的账本名 | 日常 |
| 加入提示 | 你以「X」加入了「Y」 |
| 加入中 / 加入失败（`JoinCoordinator.swift:16,31`，去掉「账本」二字，旅行和账本通用） | 正在加入…／无法加入 |

## 6. 测试

- LedgerPersistence：
  - `claim` 在没有 profile 时写入该成员名；已有 profile 名时不覆盖。`claimAsNew` 同理。（`SyncStateTests`）
  - 新建「日常」：`createLedger(name: "日常", type: "notebook", …)` 后 profile 名为传入的名字（已有覆盖，补一个 `notebook` 封面断言）。
- 「有没有账本」写成 `LedgerStore.hasLiveLedger()`（未删除的账本数 > 0，已归档也算），测在 `LedgerStoreTests`：无账本为假，建一本为真，删掉后为假。App 没有单测 target，`FirstLaunch` 只组合它和 UserDefaults，不单测。
- XCUITest（总 spec §9 第 1、4 条）：
  - 全新安装 → 欢迎屏 → 不填名字点「日常记账」出现红字 → 填名字 → 「日常记账」→ 首屏出现「日常」大卡片，头像是名字首字。
  - 用 `musubicho://join?...` 启动全新安装 → 不出现欢迎屏 → 认领 → 出现「你以…加入了…」→ 返回首屏大卡片是这趟。

## 7. 实现顺序

1. `LedgerStore.claim` / `claimAsNew` 写 profile 名 + 测试。
2. `FirstLaunch` 与 `WelcomeView`，`SceneDelegate` 接入，「日常」创建。
3. `JoinCoordinator` 关欢迎屏 / 失败回退；`LedgerSyncChrome.onClaimed` 带名字并弹 Toast。
4. XCUITest。

## 8. 不做

- 欢迎屏里的「收到邀请？」入口、粘贴邀请链接（总 spec §10）。
- 头像选择（设置里已有）。
- 多步引导、权限申请（相机、通知）前置。

## 9. 待定

无。登录过的人重装见 §4.3a。
