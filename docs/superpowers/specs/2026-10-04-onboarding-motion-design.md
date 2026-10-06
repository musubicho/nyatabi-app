# Onboarding 动效 Spec

日期：2026-10-04。状态：已讨论定稿，待实现。
原型：[Onboarding Motion 画板](https://claude.ai/artifact/DgfmP7YttXMY4uqy3wgVnn)（A · 绘卷长镜头为选定方向；恢复数据 loading 与选完 → 首页两块同样采用）。
上游：ROADMAP「旅行与日常」决策（首次启动问一次旅行 / 日常）；`design-system` skill（颜色、按钮两套、间距）。

## 1. 范围

- 未登录的首次启动：绘卷 3 页 + 选择页 → 选完转场 → 首页。
- 已登录重装：不放绘卷，直接进入恢复数据场景；失败仍走现有离线卡片。
- 选完 → 首页的转场（旅行 → 首页空状态卡；日常 → 日常账本 cell）。

不做：多语言各自的插画、引导内的登录、引导重看入口、视频 / Lottie。

## 2. 故事

一趟旅行，同一幅横向长卷，镜头往右推。

| 页 | 景 | 标题（en 源 / zh-Hans） | 说明 | 小动作 |
|---|---|---|---|---|
| 1 | 早晨，富士 + 街景，猫坐行李箱 | Travel, and leave the money to me / 出门旅行，钱交给我 | Bring Musubi along. Plan, record and split — just say it. | 开场入场 |
| 2 | 街景右段 | Say it, and the plan's ready / 说一句，行程就排好 | Tell Musubi where and for how long… | 用户一句话 → 饭团出行程卡（D1、D2、截图读到的酒店） |
| 3 | 车站（`onboarding-station`），猫举手机 | Snap it, and it's recorded / 拍一下，就记好了 | Amount, merchant, who paid and how to split… | 小票飞进卡片 → 「已记账 · 撤销」 |
| 4 | 傍晚，居酒屋 | Say it, and it's fixed / 说一句，就改好 | No forms. Who's treating, who had the drinks… | 分账卡 → 「酒只有我和小林喝了」→ 金额重算 + 酒水标签 |
| 5 | 夜晚（`onboarding-sky-night`），亮灯的家 | No math when you're back / 回来不用算 | Who paid what and who owes whom… | 头像 + 账单 + 「清」印章 |
| 选择 | 镜头上抬，面板升起 | 现有 `WelcomeView` 文案 | | 面板元素依次进场 |

文案按 AGENTS.md：代码里写英文，zh-Hans / ja 进 String Catalog，跑 `scripts/check-l10n.sh --sync` 到 `l10n ok`。

## 3. 结构

目录 `App/Sources/Screen/Onboarding/`。

| 单元 | 职责 | 依赖 |
|---|---|---|
| `OnboardingView` | 横向分页 `ScrollView`，滚动偏移驱动视差层、天色、猫姿势、标题透明度、选择页上抬 | `OnboardingBeat`、`WelcomeView` |
| `OnboardingBeat` | 每页的小动作，吸附停稳后触发一次；同一次启动回到该页直接显示终态 | 无 |
| `WelcomeView` | 保留取名 + 两个选项和现有 accessibility id，作为最后一页；加依次进场 | 无 |
| `RestoringScreen` | 全屏，与引导同一套场景：各层按引导的视差系数无限循环，猫走路；文案在地平线下方。首页进入 `.restoring` 时 present，`.start` / `.offline` 时交叉淡出 dismiss | `RestoringModel` |
| 选完转场 | 向 `HomeViewController` 取目标 cell 的 frame，在 modal 内把选中卡片变形过去，再与首页交叉淡出并 `dismiss(animated: false)` | `FirstLaunch.finish` |

`FirstLaunch.presentWelcome` 改为呈现 `OnboardingView`；`restore` 分支不变，只换 `.restoring` 的视图。

「跳过」：镜头直接拉到选择页，不跳过取名和选择。

## 4. 动效参数

### 视差（偏移 = 滚动距离 × 系数）

| 层 | 系数 | 内容 |
|---|---|---|
| 天空 | 0.02 | 太阳每页下沉 28pt；第 3→4 页叠暖色渐变变成傍晚，第 4→5 页淡入夜空（没有太阳，只有月亮） |
| 远景 | 0.35 | 富士、云（云自身 9s 往返漂） |
| 中景 | 0.85 | town → `onboarding-station` → `onboarding-home`；第 4–5 页压暗（colorMultiply） |
| 路面 | 1.0 | 路面虚线、指示牌、邮筒 |
| 前景 | 1.15 | 草丛，挡在猫前 |

视差只改 `offset`，不触发布局；插画预解码；不用模糊。目标 ProMotion 120Hz。

### 猫

- 固定在屏幕中央。滚动中 → `onboarding-cat-walk-1…8` 八帧步态循环，每帧 0.1s（起伏画在帧里）；停 → 8 帧过渡 `onboarding-cat-settle-1…8`（停步 → 转身 → 放倒箱子 → 起跳 → 落座 → 挥旗，每帧 0.07s），再进 8 帧待机 `onboarding-cat-idle-1…8`（眨眼、甩尾、挥旗、歪头轮换，约 4.3s 一圈）。起步时倒放 settle（每帧 0.045s）。换图不做交叉淡化，不再程序呼吸。引导和恢复页共用 `OnboardingCat`。
- 往回滑时水平翻转。第 2 页停稳：settle 落座后接 8 帧 `onboarding-cat-snap-1…8`（跳下箱子 → 掏手机 → 小票冒出 → 拍），停在第 8 帧；从这里起步倒放 snap 8→5 再接 settle 3→1。小票在 snap 第 8 帧后飞出（beat 内延迟 1.05s）。
- walking 变化的那次渲染就从过渡第一帧开始（不等 onChange 记下时间），避免先闪一帧终态。

### 翻页

- 松手按页吸附；「继续」按钮 `.spring(duration: 0.9, bounce: 0.1)`；吸附触发 `.sensoryFeedback(.selection)`。
- 标题和说明透明度跟随离页中心距离，0.35 页时为 0。
- 页码点：当前点宽 7 → 22pt，弹簧。

### 小动作（停稳后 150ms 开始）

- 开场：天空淡入 0.9s → 富士升 60pt（+0.15s，1.0s）→ 街景升起（+0.3s）→ 猫落地（+0.65s，bounce 0.4）→ 字标（+1.0s）。
- 第 2 页：账本卡片弹出（+0.3s）→ 小票弧线飞入 0.82s（`keyframeAnimator`，x easeIn、y easeOut 合成弧线，缩小并旋转）→ 金额 `.contentTransition(.numericText())` 0 → 1,280（+1.65s）→ 卡片放大到 1.07 再回。
- 第 3 页：头像依次弹出，间隔 80ms → 连线 `trim` 描出 0.6s → 「清」印章缩放 2.2 → 0.9 → 1、−14°，落下时 `.impact(.rigid)`。

### 选择页

- 第 3 页 → 选择页的滚动进度同时驱动：场景上移 160pt（不缩放，缩放会让天空露边），面板升起；全程跟手。翻页按钮在上抬 1/4 时淡出完。
- 面板元素停稳后依次进场，间隔 60ms。

### 选完 → 首页

- 选中卡片抬起：0.17s，放大到 1.03；其余元素 0.26s 淡出。
- 变形到目标 cell frame：`.spring(duration: 0.62, bounce: 0)`，替身卡片内容 0.15s 先淡掉。
- 0.45s 后替身卡片 0.25s 淡出露出首页真卡片，随后 `dismiss(animated: false)`。引导用 `.overFullScreen` 呈现，首页一直在下面渲染；转场期间「检测到账本就关欢迎页」的保护暂停。

### 恢复加载

- 全屏，场景与引导一致（天空、太阳、富士、街景、路面、草丛），各层按 0.35 / 0.7 / 1.0 / 1.15 循环平移，猫走路。
- 完成：首页进入 `.restored`，循环在 0.6s 内减速停下，猫坐下并跳一下，标题换成「都回来了」+ 抹茶勾 `.symbolEffect(.bounce)`；停留 1s（总时长至少 1.2s）后交叉淡出到首页账本列表。
- 账本行不在恢复页里逐条出现，交给首页列表本身。

### 无障碍

- 减少动态效果：关视差和走路；翻页改淡入淡出；小动作直接显示终态。
- VoiceOver：每页读标题 + 说明，插画 `accessibilityHidden`。
- 深色模式：插画层与登录页一致不变；页面底色、面板、卡片、文字走 asset 颜色。

## 5. 插画

放 `Assets.xcassets/Onboarding/`，@2x / @3x。

| 资源 | 规格 | 内容 |
|---|---|---|
| `onboarding-home` | 透明 PNG，约 5.3:1（同 town） | 住宅小巷、红灯笼居酒屋，末尾一栋窗户亮暖灯 |
| `onboarding-cat-walk-1…8` | 透明 PNG，@3x 390×500（宽 130pt，顶部留 80px 给跳跃），底线对齐 | 侧面拖行李箱走路，左右腿交替 |
| `onboarding-cat-settle-1…8` | 同上；4–8 帧按箱子位置钉住 | 走路到坐上箱子 |
| `onboarding-cat-idle-1…8` | 同上；按箱子与 settle-8 对齐 | 坐箱子待机小动作 |
| `onboarding-cat-snap-1…8` | @3x 630×500（宽 210pt，左右各留 120px），按箱子钉住、按猫身高缩放 | 坐 → 跳下 → 举手机拍小票 |
| `onboarding-sign` / `-post` / `-grass-a` / `-grass-b` | 透明 PNG | 指示牌、红色邮筒、两种草丛 |

流程：

1. `codex exec` 生图，每次附 `login-cat`、`LedgerCat.icon/Assets/musubi-cat.png`、`login-town`、`login-fuji` 作风格参考；chibi、深棕描边、平涂 + 柔和阴影；直接要透明 PNG，不抠底。
2. 每样 2–3 个候选，替换画板原型里的占位，在动起来的状态下挑。
3. 选定后 `sips` 导出 @2x / @3x 入 asset catalog。

## 6. 测试

- `FirstLaunchUITests`：两条首次启动用例先点 `onboarding-skip` 再走现有步骤；新增一条：滑完三页到选择页、`welcome-trip` 出现。
- 恢复用例保留 `home-restoring` 的 id 和文案断言。
- 手动：真机 120Hz 下滑动不掉帧（Instruments Animation Hitches）；开减少动态效果走一遍；深色模式检查纸色是否走 asset。
