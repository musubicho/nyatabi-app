# Share Extension：分享链接、地点、文字和 PDF

2026-10-10。在 [Share Extension：从相册分享截图记账](2026-10-07-share-extension-design.md) 的基础上，让扩展接受网页链接、地图地点、文字和 PDF。

## 目标

分享的东西不只是小票截图。常见的还有：

- Apple Maps / Google Maps 里的一个地点
- 航司、酒店的确认页链接，或电子票 PDF
- 餐厅、景点、攻略页面
- 确认邮件里复制出来的文字

账本仍由用户在面板里手选。App 按内容和目标账本决定落点：直接存成行程想法，或者进对话由主模型出 booking / plans / expense 卡片。

## 已定的决定

- 面板的账本选择器不变，**用户手选的账本说了算**。Jev 只判断意图，不决定落点。
- 第一版支持四类：Apple Maps 地点、Google Maps 地点、任意网页链接、文字 / PDF。
- 地点分享到普通账本（非行程）时，当作消费地点进对话，主模型出 `propose_expense`。
- 地点分享到行程时，**在扩展里确认后直接关掉，不跳回 App**，方便在地图里连续收地点。下次打开 App 时解析地点、存成想法（无日期的 plan），不调模型。
- 只有网页链接需要 Jev。地图链接在设备上就能确定是地点；文字和 PDF 直接进对话。
- PDF 优先用文字层，过质量闸门才用；不过就渲染成图片走收据链路。
- 走文字路径的 PDF 第一版不保留原件。

## 分流

| 分享内容 | 提取（设备上） | 目标是行程 | 目标是普通账本 |
|---|---|---|---|
| Apple / Google Maps | 解析成 `Candidate`（名字、地址、坐标、providerId） | 扩展里确认、不跳转；App 下次 active 时静默存成想法 | 进对话，`send(备注, places: [candidate])` |
| 网页链接 | App 内抓取 title、og、JSON-LD、截断正文 | Jev：`place` → 地理编码后存成想法；`booking` / `expense` → 带提示进对话；`other` → 进对话 | Jev：`booking` / `expense` → 带提示进对话；其它 → 进对话 |
| 文字 | 原文，上限 4000 字 | 进对话 | 进对话 |
| PDF，文字层合格 | 逐页 `PDFPage.string`，最多 4 页，上限约 8000 字 | 进对话（`SharedSource` 附件） | 进对话 |
| PDF，文字层不合格 | 渲染成页面图片，最多 4 页 | 收据链路 | 收据链路 |

- 抓不到网页（要登录、超时、空页）：进对话，只带 URL 和标题，主模型可用 `web_search` 补全。
- LobeHub 模式没有 Jev：网页链接一律直接进对话。
- 地理编码失败：退回进对话。

## 扩展（`App/Share`）

- 激活规则改成谓词：图片（最多 20，不变）、1 个 web URL、文字、1 个 PDF。
- 同一次分享带多种类型时只取一种，优先级：图片 > PDF > URL > 文字。和 URL 一起来的文字只当标题提示。
- `ShareInbox.Item.pages` 换成 `content` 枚举：`pages([String]) | pdf(String) | link(url, title?) | text(String)`。不做旧格式兼容。
- 扩展只落盘原始内容，不联网。地点预览的名字和地址只从本地拿：Apple Maps URL 的 `q` / `name` / `address` 参数，或分享时附带的文字；都没有时显示「Apple 地图地点」/「Google 地图地点」。

### 界面

见 Design 画布「Nyatabi Share Extension」第二排 v2（https://claude.ai/artifact/YbvCzHH3MUfndVkYeRYdWc）。

- 统一外壳：标题「存到 Nyatabi」，预览区 → 「存到」账本行 → 备注行 → 全宽主按钮（`.glassProminent` + `.controlSize(.large)`）→ 一行说明。账本选择页不变。
- 每种内容只换预览区、备注占位例子和按钮文案：

| 内容 | 预览 | 主按钮 |
|---|---|---|
| 截图 | 页面缩略图（不变） | Open Nyatabi to Read |
| 地点 → 行程 | 地图卡片：名字、地址、来源 | Add to Ideas |
| 地点 → 普通账本 | 同上 | Open Nyatabi to Record |
| 网页链接 | 域名、标题、摘要 | Open Nyatabi |
| PDF | 首页缩略图、文件名、页数 | Open Nyatabi to Read |
| 文字 | 原文前几行（渐隐）、字数 | Open Nyatabi |

- 地点 → 行程点「Add to Ideas」后：写进 inbox，面板换成确认页「已加到想法」（地点名 · 行程名），「撤销」删掉这条 inbox 条目并回到上一步，「完成」或 2 秒后关闭扩展，不调 `openApp`。

## App（`ShareImport`）

导入结果从「一张收据」变成三种落点：`receipt(receiptId)`、`chat(text, places, source)`、`idea(planId)`。

- **图片**：不变。
- **PDF**：先过 [PDF 文字质量闸门](#pdf-文字质量闸门)。合格 → `chat`，附 `SharedSource(kind: .document)`；不合格 → PDFKit 渲染成图片 → `saveReceipt` → 收据识别页。
- **文字**：`chat`，消息文字 = 备注 + 原文。
- **链接**：先推到账本页，顶部显示「正在读取链接…」，后台解析：
  1. 地图链接：Apple Maps 用现有 `AppleMapsLink`；新增 `GoogleMapsLink`（展开短链、解析名字和坐标、MKLocalSearch 对齐）。
  2. 其它网页：抓取，超时 5 秒，最多读 512KB，提取 title、og、JSON-LD 和正文，再调 `POST /agent/share/route` 拿 intent。
  3. 按[分流](#分流)表落地。
- 每次 active 只落地一条要跳转的条目，其余留到下次。落地前先推到目标账本页，600ms 后还没好就弹「Reading what you shared…」；处理完时用户还停在这个账本页才继续推收据页或对话。
- 对话类落地（文字、链接、文字层 PDF）要等消息发出去才删 inbox 条目；发送失败（例如没登录 AI）条目保留，本次运行内不再重试，下次启动再来。读不了的 PDF / 图片直接删掉并提示「Couldn't read what you shared」。
- 附件发给模型时包在 `<attachment>…</attachment>` 里；记忆抽取只读用户自己写的文字，跳过这些块。
- 抓网页只允许公网 http(s)，重定向到局域网 / 本机地址或 https→http 降级时停止；按 `Content-Type` 或 `<meta charset>` 解码。
- **地点 → 行程**：`ShareImport.run` 在 scene active 时静默处理，不导航、不弹 toast。解析成功就写一条想法并删掉 inbox 条目；没网或解析失败就留在 inbox，下次 active 再试。同一次 active 里还有要跳转的条目（截图、链接等）时照常跳转。

## 对话附件 `SharedSource`

网页正文塞进消息文字会让气泡很难看，主模型又没有读网页的工具，所以新增一种消息附件：

```
SharedSource { kind: link | document, title, url?, excerpt, hint? }
```

- 气泡里显示一行：链接是域名 + 标题，PDF 是文件图标 + 文件名。
- 发给模型时是一段英文文本块：`Shared page: <title> (<url>)` 加 excerpt；有 hint 时加一行，比如 `Likely a booking confirmation`。
- 备注为空时，用户消息文字用 `"Take a look at this"`（走本地化）。

## PDF 文字质量闸门

有文字层不等于能用。两关都过才走文字路径：

1. **规则**
   - 平均每页非空白字符 ≥ 50，否则视为没有文字层。
   - 替换符、私用区、控制字符占比 > 2% → 乱码。
   - 长度 ≤ 2 个字的行占比 > 40% → 碎片化。
2. **Vision 交叉校验**：第 1 页渲染成图片，`RecognizeTextRequest` 做 OCR，取关键 token（长度 ≥ 3、至少含一个数字的字母数字串：金额、航班号、订单号、日期片段），在文字层里能找到 ≥ 50% 才算可信（真实银行 PDF 的正常文字层为 73–79%，扫描件为 0%，见 `evals/results/2026-10-10-share-pdf-gate`）。纯字母编码（如 `NRT`）不算，避免把普通单词当成关键 token。

阈值用 eval 校准。顺序错乱（多栏交错）闸门挡不住，交给主模型理解。

## Jev 分流接口

**Harness**：新增 `share/jev.ts`，导出 `routeShare`。把 `memory/jev.ts` 里的 `ask` 和 `JevCall` 挪到共享位置复用。

state（英文）：

```
Shared link: <url>
Page title: <title>
Page type: <og:type / JSON-LD @type>
Page text: <截断到约 1500 字>
User note: <备注>
Target: trip "<名字>" (<日期>) | ledger "<名字>"
```

一个 `choice` 问题 `intent`：

- `place`：可以去的地方（餐厅、景点、店铺、酒店房源）
- `booking`：已订好的航班、火车、酒店或活动的确认页
- `expense`：已付款的订单或账单
- `other`

`confidence` 不到门槛（先用 `JEV_LIMITS.min = 0.7`，eval 校准）按 `other` 处理。

**Server**：`POST /agent/share/route`，body `{ url, title, type, text, note, target }`，返回 `{ intent }`。

- 和 `memoryRoute` 一样走 `AgentMemoryService.enabled`（配了 Jev、AI 同意、Jev 预算未用完），用量记 `kind: 'jev'`；记账失败只打日志，不影响返回。
- 超时 3 秒。没配 Jev、超时、报错都返回 `other`，App 不报错。

## 测试

- 单元：`ShareModel` 类型取舍与优先级、`Item` 编解码、`GoogleMapsLink` 解析、网页元数据提取（本地 HTML fixture）、PDF 质量闸门（正常 / 乱码 / 碎片化 fixture）。
- E2E（`sim-e2e.sh`）：分享 Apple Maps 链接到行程，断言新增一条想法。
- Eval（进 repo，登记到 `evals/README.md`）：
  - `evals/share-intent.ts`：20–30 个真实页面快照（航司确认页、Booking、Tabelog、小红书、新闻等），测 Jev intent 准确率，校准门槛。
  - PDF 闸门：约 10 份真实 PDF（正常、乱码、多栏），校准规则和 OCR 阈值。

## 不做

- 扩展里的 Jev 判断或自动选账本。
- 服务器端抓取任意 URL。
- 文字路径 PDF 的原件保存与挂载。
