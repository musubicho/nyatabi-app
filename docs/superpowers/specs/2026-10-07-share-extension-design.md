# Share Extension：从相册分享截图记账

2026-10-07。界面见 Design 画布「Nyatabi Share Extension」（https://claude.ai/artifact/YbvCzHH3MUfndVkYeRYdWc），采用方案 A。

## 目标

在相册多选 1–4 张截图（例如一张长账单截成的几屏），分享给 Nyatabi，确认账本后直接跳进 App 的小票识别页，这几张作为同一张多页小票识别（多页小票见 `3f6e314`）。

## 流程

```
相册多选 → 分享 → Nyatabi 扩展
  ├─ 读 App Group 里的账本快照，显示确认页（缩略图、记到、补一句）
  ├─ 点「打开 Nyatabi 识别」
  ├─ 原图写进 App Group 的 ShareInbox/<uuid>/，最后写 item.json（账本 id、补充的话、页文件名、时间）
  └─ 沿 responder chain 找到 UIApplication，open("nyatabi://share/<uuid>")，然后结束扩展
主 App
  └─ 每次 scene 变为 active 时导入 ShareInbox 里有 item.json 的条目 → 多页小票 → 打开账本 → 小票识别页
```

- 拉起主 App 用的 responder chain 调 `UIApplication.open` 在 iOS 26/27 实测可用，但 Apple 不承诺支持。拉不起时截图仍在收件箱，下次打开 App 时导入，不丢。
- 导入只在 scene 变为 active 时触发，URL 本身不带数据；`nyatabi://share` 只负责把 App 拉到前台。

## App Group 与数据

- App Group：`group.dev.innei.musubicho`，主 App 与扩展的 Debug / Release entitlements 都加。
- 扩展不打开 SQLite。主 App 在首页 rows 变化时把账本快照写到 `share-ledgers.json`：`HomePicker.choosable` 的顺序和名字、是否旅行、副标题，以及默认账本 `HomePicker.target(nil, …)`。扩展的列表与首页记账输入框一致。
- 两个 target 共用 `App/Share/Shared/ShareInbox.swift`：路径、快照和 item 的 Codable 结构。

## 扩展

- target `NyatabiShare`（app-extension，`dev.innei.musubicho.share`），UIKit 宿主 + SwiftUI：确认页与选账本在同一个 NavigationStack 里 push。
- 激活规则只认图片，上限 20 张；超过 4 张只收前 4 张并提示。设成 4 会让选 5 张时分享面板里不出现 Nyatabi。
- 缩略图用 ImageIO 降采样，控制扩展内存。
- 没有快照（装好还没打开过 App）时「记到」显示「打开 Nyatabi 后选择」，导入时用首页默认账本。

## 主 App

- 导入：账本取 item 里的 id（存在、未归档、可写），否则首页的默认账本；都没有就留在收件箱。页面复用 `ReceiptCapture` 的压缩与元数据逻辑，调 `saveReceipt(ledgerId:pages:)`，成功后删目录。坏掉的 item.json 跳过并保留原图。
- 导入后导航栈换成「首页 → 账本 → 小票识别页」，`recognize` 条件与 App 内选图一致。
- 补充的话：`recognizeReceipt` 加 `note`，`DeviceRunner` 把它接在 "Record this receipt" 后面作为同一条用户消息。

## 测试

- 单元测试：伪造收件箱条目 → 导入 → 页数和顺序、账本 id、目录已删除；item.json 损坏时不崩溃并保留原图。
- 模拟器手测：相册多选 3 张 → 分享 → 确认页 → 跳进 App 开始识别。

## 不做

- 扩展里识别或登录。
- 分享网页、PDF、文字。
- 操作按钮（见 ROADMAP「操作按钮导入截图」）。
