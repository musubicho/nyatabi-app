# Invite 段：多机同框

日期：2026-10-12。状态：设计已确认，待用户审 spec。

## 1. 问题

Launch 视频里的 invite 段（Ep1 14–19s，Full 20–26s）只出现主机一台手机，画面是 Invite 页：Alex、Sam 的状态依次从 Invite 变成 Sent，再变成 Joined。主机录屏 `ep1-invite` 里有两次 `touch`（3.16s、4.56s）和两次 `joined`（3.67s、5.07s），但画面里看不到另一台手机，所以「碰一下手机就把朋友拉进来」这个特点没有表现出来。

## 2. 目标与边界

- invite 段改成三机同框：主机在中间，Alex 在左、Sam 在右。每次 `touch` 时，对应的朋友手机倾身用顶部碰主机顶部，屏幕显示被邀请方的真实页面。
- Ep1 和 Full 两条视频都生效。
- 不包含：其他段落用多台手机；俯拍桌面的构图；Alex、Sam 各自录一段。

## 3. App 侧：被邀请方录屏（`accounting-ios-promo`）

新增 promo 场景 `ep1-invite-guest`，和现有场景一样注册在 `PromoScene`，用 `scripts/promo/record.sh ep1-invite-guest` 录制，产物放在 `nyatabi-promo/recordings/ep1-invite-guest.{mp4,timeline.json}`。

页面流程：

1. 打开 `JoinNearbyViewController`，停在「Waiting for a nearby friend to invite you」。
2. 约 2 秒后注入一条来自 Innei 的邀请（`Kansai with friends`），并打上 `touch` 标记。确认框用 App 原本的样式：「Join "Kansai with friends"? / Innei invited you to join」。
3. `touch` 后约 0.35 秒点 Join，tap ripple 和现有场景一样会录进 timeline。
4. 走 `JoinCoordinator.join` 进入行程页，打上 `joined` 标记，然后停留约 1 秒。

邀请信号由 promo 直接注入，不经过真实的 NearbyChannel 和 UWB，与主机侧 `PromoNearby.approach` 的做法一致。所有改动都放在 `#if DEBUG` 里，只在 `PromoScene.launched` 时生效。

Alex 和 Sam 共用这段录屏。行程页显示的内容对两人一样，所以录一次就够。

## 4. Remotion 侧：多机渲染（`nyatabi-promo`）

### 4.1 Phone3D

- 新接口是 `phones: { clips, poses, bezel? }[]`，同一个 `ThreeCanvas` 里渲染多个 `Rig`，每个 Rig 有自己的屏幕贴图（`useScreenTexture`）和阴影。
- 只有一台手机的调用方（其他段落、Sandbox）行为不变。
- 浮动（bob、sway、tilt）每台手机各自错开相位，避免三台手机动作同步。

### 4.2 Story 数据

- `BeatSpec` 新增可选字段 `guests?: GuestSpec[]`。`GuestSpec` 包含：`recording`（录屏 id，这里两位都是 `ep1-invite-guest`）、`side`（`'left' | 'right'`）、`touch`（对应主机录屏里第几次 `touch`，从 0 开始）。
- `teasers.ts` 的 ep1-invite 和 `full.ts` 的 ep1-invite 都写上：`[{ side: 'left', touch: 0 }, { side: 'right', touch: 1 }]`。

### 4.3 对齐

- `resolve` 已经给主机录屏算出了变速分段（`planSegments` / `segmentClips`）。用同一套分段，求出主机第 n 次 `touch` 在成片里落在哪一帧，记为 `hostTouch[n]`。
- 被邀请方录屏按 1 倍速播放，起点安排在让它自己的 `touch` 刚好落在 `hostTouch[n]` 上。
- 被邀请方录屏比 invite 段短的部分，开头停在第一帧，结尾停在最后一帧，复用 `withHold` 的做法。
- 录屏缺失（比如还没录）时，严格模式（`strict`）下报错；非严格模式下不显示朋友的手机，回到现在的单机画面。

### 4.4 镜头动作

时间都以 invite 段为参照，帧数按 60fps 计算。

| 时刻 | 主机 | 朋友（第 n 位对应第 n 次 `touch`） |
|---|---|---|
| 段开始，0～0.6s | 缩到约 0.72 倍，移到画面中间 | 从画面外两侧滑入，约 0.55 倍，略朝向主机 |
| `hostTouch[n]` 前 0.45s | 不动 | 对应的朋友倾身靠近，顶部朝主机顶部 |
| `hostTouch[n]`，保持约 0.4s | 有约 6px 的轻微受击位移 | 两台手机的顶部相碰 |
| 碰完 0.5s 内 | 回到原位 | 回到原位 |
| 第二次 `joined` 后 0.3s 到段结束前 | 恢复到这一段原本的 pose | 两位朋友滑出画面 |

- 所有入场、碰头、退场都用起步和落地速度为 0 的缓动（`smooth`），不用 `snappy`。
- 朋友在画面上的时候，关闭主机的 punch 放大，也不展开右侧小票。朋友退场后小票再展开，打出「+2 travelers」这一行。
- 字幕「Tap phones to bring friends in.」位置不变。渲染后检查它不和左边 Alex 的手机重叠，重叠的话把 Alex 往下移。

## 5. 测试与验证

单元测试（`node --test`）：

- 对齐：在 Ep1 和 Full 中，被邀请方录屏的 `touch` 换算到成片后，与 `hostTouch[n]` 相差不超过 1 帧。
- 平滑：invite 段内三台手机的 x、y、rotateZ，每帧速度变化不超过阈值，沿用 `poses.test.ts` 里测「速度突变」的方法。
- 单机段落：生成的 phones 只有一台，pose 和改动前一致。

渲染验证：

- 渲染 Ep1 和 Full，逐帧看两次碰头：顶部是否真的碰上，主机列表变成 Joined 的时刻是否跟在碰头之后。
- 用帧间测量确认三台手机都没有跳变。
- 截取 invite 段的 0.5 倍速对比片给用户看。

## 6. 工作量

- App 场景加录屏：约 1 小时
- Remotion 多机改造：约 2～3 小时
- 渲染和逐帧验证：约 30 分钟
