# Launch 视频横屏完整版

日期：2026-10-12。状态：已实现（`nyatabi-promo` 分支 `feat/landscape`）。

## 1. 目标与边界

给 YouTube 和 X 横屏播放出一条 16:9 的完整版。内容就是现有的 Full 2:20，英文和中文各一条。

产出：

| Composition | 尺寸 | 输出 |
|---|---|---|
| `FullWide` | 1920×1080，60fps，139.95s | `out/FullWide.mp4` |
| `FullWide-zh` | 同上 | `out/zh/FullWide-zh.mp4` |

不包含：横屏的 Ep1–Ep4 预告、YouTube 缩略图、章节、新录屏、新文案。

## 2. 已定决策

| 编号 | 问题 | 决策 |
|---|---|---|
| W1 | 用途 | YouTube / X 横屏全屏观看 |
| W2 | 剪辑 | 只做 Full，故事、时间、录屏、文案、音乐和竖屏 Full 完全一致 |
| W3 | 语言 | 英文 + 中文 |
| W4 | 做法 | 版式按 format 切换（portrait / landscape），不做竖屏加边框，也不重新编排镜头 |
| W5 | 竖屏 | 现有竖屏渲染结果必须逐帧不变 |

## 3. 横屏版式（1920×1080）

```
┌──────────────────────────────────────────────────────────┐
│ ● NYATABI · Full          │  Tell it the trip.           │
│                           │  Get a route.                │
│        ┌──────┐           │     ┌──────────────┐         │
│        │phone │           │     │   receipt    │         │
│        │ 860px│           │     │              │         │
│        └──────┘           │     └──────────────┘         │
│ ~~~~~~~~~~~~~~~~~~ 猫和街景（下方约 45%）~~~~~~~~~~~~~~~ │
└──────────────────────────────────────────────────────────┘
   手机列中心 x ≈ 640             右栏 x 1080–1820
```

- 手机高 860px，中心在 x ≈ 640。局部放大（punch）对准手机列，不挡小票。
- 小票固定在右栏，出纸口在 y ≈ 940。横屏放得下手机和小票，竖屏里小票出现时手机左移缩小的动作关掉。
- hook 和字幕在右栏小票上方；act 标题和字幕在 punch 时照常淡出。
- 碰一碰邀请：主手机回到画面中心，两台同行人手机从画面外进来，小票照现在的逻辑滑走。
- 背景地平线约 y 1040，街景和猫不变，猫走在小票下方。
- 片尾长小票滚动和 CTA 卡片按 1080 高重新居中、缩小。

## 4. 实现

1. `EpisodeSpec` 加 `format?: 'portrait' | 'landscape'`，和 `locale` 同级。`widen(spec)` 生成横屏 spec，id 在语言后缀前加 `Wide`（`Full` → `FullWide`，`Full-zh` → `FullWide-zh`），所以 `render.sh --lang zh FullWide` 不用改。
2. `layout.ts` 改成 `layoutFor(format)`，返回视频尺寸、手机高度、舞台偏移、小票、文字、punch、猫、背景地平线和缩放、同行人位置、片尾尺寸。portrait 返回的值和现在的常量完全一样。
3. 姿态相关函数（`phonePoses`、`punchPose`、`hostPose`、同行人姿态）接收 layout。剧本里的姿态按 `phoneHeight / 1440` 缩放后平移到手机列，`full.ts` 不改。
4. `Root.tsx` 按 spec 的 format 注册尺寸。

## 5. 验证

- 竖屏不变：改动前后各渲染 Full、Ep1（英文、中文）各 10 帧 still，md5 一致。
  - 实测：英文 20 帧完全一致；中文 20 帧里 8 帧有 ±1/255 的像素差，集中在曼谷街景带。二分确认原因只是多注册了两个横屏 composition（还原 `episodes.ts` 即恢复一致），和版式代码无关，肉眼不可见。
- 单元测试：`layoutFor('portrait')` 等于原常量；两种 format 下同行人的画面外位置确实在画面外；`FullWide`、`FullWide-zh` 在 composition 列表里。
- 抽帧检查（中英文各一遍）：hook、4 个 act、邀请、两个 punch、片尾长小票、CTA。看字幕溢出、遮挡、缺字。
- 渲染两条完整 MP4，时长 139.95s ±0.1s，1920×1080。
