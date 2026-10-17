# iPhone Duo：Onboarding 两页布局

2026-10-18 讨论确认。设计稿：[Duo Onboarding 画板](https://claude.ai/artifact/R2yr1vYGpSpKXHkQjQXJhE)（采用 B）。经验来源：lody-ios `docs/iphone-duo.md` 与 `docs/superpowers/specs/2026-10-17-wide-layout-design.md`。标 **（builder's call）** 的是实现者可自行决定的部分，其余由用户确认。

## 背景

iPhone Duo 是可折叠 iPhone，idiom 始终是 `.phone`。app 现在只支持 iPhone 竖屏（`TARGETED_DEVICE_FAMILY: 1`，`UISupportedInterfaceOrientations` 只有 portrait），但 Duo 内屏忽略方向限制，展开后横屏 951×669pt、竖屏 669×951pt，合上的外屏 466×678pt。

在 Duo 上实测（Xcode-beta 27.2，模拟器 `iPhone Duo` `C10DDA0B-…`，展开横屏）：除 Onboarding 外，其他页面 UI 正常；Onboarding 坏了：

- 所有尺寸都乘 `width / 390`，横屏下系数 2.44。
- 标题 top = `height × 0.56 + 96 × unit` ≈ 609pt，被 Next 按钮盖住；副标题挤到按钮下方贴近底边。
- Next 按钮 `maxWidth: .infinity`，拉成约 900pt。
- 猫居中，正好坐在折痕上（x 455.5–495.5pt）。
- Skip 贴着竖向状态栏。

同样的写法在：`OnboardingView.swift:43-46`、`OnboardingScene.swift:17-18`、`OnboardingBeat.swift:37,122`、`OnboardingFootprintBeat.swift:20`、`RestoringScene.swift:17,62-63`。

## 目标

1. Duo 展开横屏时，Onboarding 以折痕为界分成两页：左页是场景，右页是文字和操作。
2. 展开竖屏、合上的外屏、普通 iPhone 都显示正确的单栏布局。
3. 展开、合上、转屏、半折时状态不丢。
4. 恢复数据页（`RestoringScreen`）使用同样的布局。

## 非目标

- 其他页面的 Duo 交互优化（用户反馈「交互不友好」）：Onboarding 定稿后单独讨论。
- iPad 支持、改变 `TARGETED_DEVICE_FAMILY` 或 iPhone 的方向设置。
- 重画插画、改文案、改每页小动画的内容。
- 铰链角度驱动的动画、读取铰链状态。

## 反目标（即使能跑也算失败）

- 用 “if Duo” / 设备型号判断布局。布局只看窗口尺寸和折痕位置。
- 按钮、输入框、文字落在折痕上，或落在竖向 bar 下面。
- 折叠或转屏时回到第一页、丢掉已输入的名字或已选头像、关掉头像选择 sheet。
- 普通 iPhone 上的 Onboarding 看起来和现在不一样。

## 布局（已决定）

| 形态 | 条件 | 布局 |
|---|---|---|
| **两页** | 窗口宽 > 高（Duo 展开横屏，含半折立着） | 左页场景 \| 右页文字 + 操作，在折痕处分开 |
| **单栏** | 其他所有情况：展开竖屏、外屏、普通 iPhone | 现在的手机布局，缩放系数改为 `min(w / 390, h / 694)` |

app 只支持 iPhone 竖屏，窗口宽 > 高只会出现在 Duo 内屏，所以只看窗口尺寸就够了，不需要铰链状态。**（builder's call）** 694 取自 iPhone SE（375×667）的 `667 / (375 / 390)`：所有普通 iPhone 上 `h / 694 ≥ w / 390`，系数仍是 `w / 390`，外观不变；只有比手机更「矮胖」的窗口（Duo 外屏、展开竖屏、两页的左页）才按高度收。

### 两页：左页（场景）

- 宽度为折痕左侧（455.5pt），沿用现在的长卷、猫走路和视差。左页下方没有文字，所以 unit 按左页宽度（`w / 390`），地平线下移到 `h - 64·unit - 24`，草丛离底边约 24pt（用户看过 0.56 / 0.68 两版后要求减少下方空白）。
- 每页的小动画（PlanBeat、ReceiptBeat、TalkBeat、FootprintBeat、SettleBeat）原本就画在场景里、相对猫和天空定位，全部留在左页。
- 左页没有任何可点控件。在左页横滑也能翻页，和手机一致。
- 最后一页：场景停在终点，不做手机上的整体上移。

### 两页：右页（文字 + 操作）

- 标题、副标题在右页垂直居中；圆点和 Next 在底部；Skip 在右上角。全部在右页的 safe area 内（竖向 bar 只出现在右页）。
- 翻页时文字淡入淡出，不跟着横向平移。
- Next 宽度等于右页内容宽度，不再拉满整个屏幕。
- 最后一页：`WelcomeView`（头像、名字输入框、两个选项）出现在右页。横屏弹出键盘约占一半高度，右页内容可滚动，保证输入框和两个选项能出现在键盘上方。

### 单栏

- 用新系数替换所有 `width / 390`；caption、welcome 的 top 也按新系数计算。
- Next 设上限宽度，内容居中（画板「展开竖屏」用 440pt **（builder's call：具体上限）**）。
- 横屏时 Skip、按钮在 safe area 内。
- 外屏（466×678，右侧有竖向状态栏）比手机矮：地平线取「0.56h」与「让最高的一页文字刚好放进圆点上方」两者中较高的位置，所有页共用同一高度；文字万一还是碰到圆点和 Next，会自己上移，保持 8pt 间距。手机上最长的第 4 页本来就放得下，所以位置不变（2026-10-18 外屏实测后补充）。
- 展开竖屏时折痕是横向的（约在屏幕中线），最后一页的表单顶边不高于折痕下沿，头像和名字输入框不压折痕（2026-10-18 竖屏实测后补充）。

### RestoringScreen

两页时左页放 `RestoringScene`，右页放标题和状态（「Restoring your trips and ledgers…」/「All back」）；单栏改用新系数。

### 形态切换

- 当前页码、已输入的名字、已选头像在任何切换中保留。
- 头像选择 sheet 打开时折叠或转屏，sheet 不关闭。
- 两页 ↔ 单栏切换时不重建 `OnboardingViewController`，同一棵视图树换布局，`@State` 自然保留（含已播放的小动画集合）。

### 审阅后补充的决定（builder's call）

- **退出 splash**：仍覆盖整个屏幕（它是一闪而过的遮罩，不是可交互内容）；两页时 mascot、wordmark、欢迎语放在右页中央，不压折痕。
- **最后一页**：右页从第 6 页的文字按滑动进度交叉淡入 `WelcomeView`；圆点和 Next 与现在一样在最后一页隐藏；场景不上移。
- **横滑**：仍是一个全宽分页 `ScrollView`，左右两栏任何位置都能滑。两页时每页文字用 offset 固定在右页，透明度跟手指连续变化（沿用 `1 - distance / 0.35`）。
- **RestoringScreen**：它本来就是全屏 present 的 hosting controller，换成同样会读折痕的 hosting controller 即可。

## 约束

- **SDK**：`reservedRegions` 只在 iOS 27.1+ SDK（Xcode-beta 27.2）里有。本机 `xcode-select` 已指向 Xcode-beta（Swift 6.4.2），但 CI（`.github/workflows/test.yml`、`testflight.yml`）用 `/Applications/Xcode.app`。按 lody 的做法保护：

  ```swift
  #if compiler(>=6.4.2)
  if #available(iOS 27.1, *) { … }
  #endif
  ```

  `#if` 只包住 `reservedRegions` 这一处。
- **分栏（builder's call，替代最初设想的 `UIArrangementViewController`）**：仍是一个 hosting controller、一棵 SwiftUI 树，在里面按折痕分左右两栏。理由：拆成两个 hosting controller 会让 SwiftUI `@State`（页码、名字、头像、已播放的小动画）在切换时丢失，退出 splash 也要跨两个 controller；Onboarding 没有导航栏按钮，arrangement 带来的「竖向 bar 只在右栏」用不上，状态栏那一列已经在 safe area 里。
- **折痕位置**：hosting controller 在 `viewDidLayoutSubviews` / `viewDidAppear` 读 `view.reservedRegions(kind: .division, options: .includeInactive)`（含 margins 的 frame），交给视图。读不到（早期布局、旧 SDK 编译）时用窗口中线 ±20pt，Duo 的折痕本来就在中线（455.5–495.5 / 951）。旧 SDK 编出的包因此也是两页布局，只是折痕位置是估计值。
- 每个屏幕是 `UIViewController` 外壳（AGENTS.md）。场景和文字可以继续用 SwiftUI，因为它们只负责绘制，没有命中 UIKit 条件。
- 不传 `CODE_SIGNING_ALLOWED=NO`。改完 Swift 跑 `swiftlint lint --quiet --force-exclude --baseline .swiftlint-baseline.json <changed files>`。
- 新增用户可见文案走 String Catalog，并跑 `scripts/check-l10n.sh --sync`（预计没有新文案）。

## 验证

- Debug 入口：`-debug-open open-onboarding:<页码>` 直接打开第 N 页（6 = 最后一页），`open-onboarding:6:keyboard` 打开最后一页并聚焦名字输入框；`open-restoring` 改为全屏，点一下关闭。Duo 内屏上 sim-use 的点击到不了 app，只能靠这些入口截图。
- Duo 模拟器（Xcode-beta 27.2）：展开横屏 6 页 + 最后一页（含键盘弹出）、展开竖屏、合上外屏、半折。截图：`xcrun simctl io <udid> screenshot --display 3`（内屏）/ `--display 1`（外屏）；折叠和转屏需要在 DeviceHub 里手动操作。
- 普通 iPhone 18 Pro：Onboarding 和 Restoring 与改动前截图一致。
- `FirstLaunchUITests` 现有用例在普通 iPhone 上通过（通过 `scripts/sim-e2e.sh` 运行）。
- 用 Xcode.app（旧 SDK）编译一次，确认保护分支被编译掉、仍能构建。

## 留给实现者

- 两页 ↔ 单栏切换的动画。
- 右页的具体字号、间距、内容宽度，以画板 B 为参考。
