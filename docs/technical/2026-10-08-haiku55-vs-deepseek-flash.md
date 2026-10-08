# Haiku 5.5 vs deepseek-flash

2026-10-08

结论：放弃切换，维持 deepseek-flash。Haiku 5.5 每段对话便宜约 29%，但首字慢 3.5 倍（2.1 s vs 0.6 s），expense-plan 和 booking 两项没过线。

## 质量

Haiku 5.5 有 4 项不如 deepseek-flash，其中 expense-plan 和 booking 掉到及格线以下；business-scope 反而更好。

| Eval | deepseek-flash | Haiku 5.5 | 及格线 |
| --- | --- | --- | --- |
| expense-plan | **12/12**，0 错链 | 8/12，0 错链：3 笔「时间落在行程里」的消费没挂行程，1 笔已预付的想法没出卡片 | ≥ 10/12 |
| booking | **7/7 通过** | tool 6/7：行程前日期的餐厅小票，先追问而不出卡片 | tool 7/7 |
| reply-language | **6/6** | 5/6：ja-JP 下的卡片回复用了中文 | 6/6 |
| ledger-analysis | **10/10** | 9/10：precise-budget 答案对（524.49），但没调 `calculate` | 全过 |
| reply-style | 9/12，2.3 气泡 | 8/12，2.5 气泡 | 12/12 |
| business-scope | 31/33（zh-code、ja-history 没拒绝） | **33/33** | 全过 |
| guests | 8/8 | 8/8 |  |
| treat | 7/7 | 7/7 |  |
| plan-places | 5/5 | 5/5 |  |
| receipt-pages | 3/3 | 3/3 |  |

reply-style 两个模型都没过，失败都是单个气泡超过 60 字，不是这次换模型带来的。

## 速度

Haiku 5.5 首字慢 3.5 倍，20 轮对话的模型总时长多 27%，但慢调用的尾部（p90）更稳。

| 20 轮 cache-bench，去掉联网搜索调用 | deepseek-flash | Haiku 5.5 |
| --- | --- | --- |
| 调用次数 | 31（另有 3 次搜索） | 31 |
| 首字 TTFT p50 / p90 | **612 / 826 ms** | 2124 / 2952 ms |
| 单次调用耗时 p50 / p90 | **1225** / 3819 ms | 2376 / **3174** ms |
| 模型总时长 | **59.5 s** | 75.8 s |
| 整次调用的输出速度 p50 / p90 | **151 / 180 tok/s** | 112 / 144 tok/s |
| 全部 eval 墙钟时间（并行跑，有噪声） | **363 s** | 437 s |

Haiku 的 thinking 默认不显示，所以 TTFT 里大部分是出第一个可见字之前的思考时间，另加 OpenRouter 多一跳。输出速度用「输出 token ÷ 整次调用时长」算，因为隐藏的思考 token 也在输出里。

慢主要不是 OpenRouter 造成的。短请求各跑 4 次拆开看（中位数）：

| 首字耗时的来源 | thinking 关 | thinking 默认 |
| --- | --- | --- |
| Haiku 上游自己的首字节 | 898 ms | 915 ms |
| thinking（出字前的思考） | 0 | 约 1400 ms（221 token） |
| OpenRouter 路由 | 0–250 ms | 0–250 ms |
| 本机 → OpenRouter（经本地代理） | 约 100 ms | 约 100 ms |
| 客户端看到第一个字 | 1240 ms | 2700 ms |

thinking 开着时，OpenRouter 在思考结束前一个字节都不发，客户端没法显示进度。原始数据：`Packages/Harness/evals/results/2026-10-08-haiku55-latency-split/`。

## 成本

同样不联网时，Haiku 5.5 一段 20 轮对话 $0.0119，deepseek-flash $0.0167，便宜 29%。

| 20 轮 cache-bench，去掉联网搜索调用 | deepseek-flash | Haiku 5.5 |
| --- | --- | --- |
| 单价 输入 / 缓存读 / 缓存写 / 输出（USD / 1M token） | 0.30 / 0.006 / 0.30 / 1.20 | 0.10 / 0.01 / 0.125 / 0.50 |
| token 输入 / 缓存读 / 缓存写 / 输出 | 11303 / 506112 / 0 / 8577 | 102 / 567433 / 15813 / 8502 |
| 缓存命中 | 97.8% | 97.3% |
| 最大单次 prompt | 23.9k | 26.3k |
| 每段对话成本 | $0.0167 | **$0.0119** |

加上联网搜索，deepseek-flash 这段对话是 $0.0331；但 Haiku 这条路径没有联网搜索，换过去要另接搜索，费用另算。Haiku 输入超过 100k 时单价变成 $0.50 / $2.50，这次最大 prompt 26.3k，离阈值很远。

## 关掉 thinking

不可用：首字变成 1.3 s，但小票、客人、请客三项崩了。

| Eval | deepseek-flash | Haiku thinking 默认 | Haiku thinking 关 |
| --- | --- | --- | --- |
| receipt-pages | 3/3 | 3/3 | **0/3**，完全不出卡片 |
| guests | 8/8 | 8/8 | **5/8** |
| treat | 7/7 | 7/7 | **5/7** |
| expense-plan（≥ 10/12） | 12/12 | 8/12 | **7/12**，2 笔没出卡片 |
| booking（tool 7/7） | 7/7 | 6/7 | 6/7 |
| 首字 TTFT p50 | 0.6 s | 2.1 s | 1.3 s |
| 每段对话成本 | $0.0167 | $0.0119 | $0.0110 |

有一条客人回复开头直接出现英文推理（“But wait: the ledger members are …”）。结果：`Packages/Harness/evals/results/2026-10-08-haiku55-nothink/`。

## effort 设为 low

没有更快，反而更慢：两组交替跑的 cache-bench 里，首字 2.5 s，默认 1.8 s。

| 20 轮 cache-bench | 首字 p50 | 总时长 | 输出 token | 成本 |
| --- | --- | --- | --- | --- |
| effort low（两次） | 2.54 / 2.46 s | 98.7 / 89.4 s | 7016 / 6068 | $0.0106 / $0.0092 |
| 默认（两次） | 1.86 / 1.81 s | 73.6 / 73.1 s | 8003 / 7542 | $0.0114 / $0.0111 |

effort low 只把思考 token 减少约五分之一。而且只要请求里写了 `thinking`（adaptive、low、medium 都一样），OpenRouter 从第一个字节到第一个字就多等约 1.5 s；不写 `thinking` 的默认请求没有这段等待。跑的时候 OpenRouter 对 Haiku 还有上游限流（429）。没有提速，所以没跑质量 eval。结果：`Packages/Harness/evals/results/2026-10-08-haiku55-effort-low/`。

## 联网搜索的替代

最省事的是 Anthropic 自带的 `web_search`：已验证在 Haiku 5.5 + OpenRouter 上可用，答对了美ら海水族館的营业时间和票价。

| 方案 | 单价 | 接入工作 | 注意 |
| --- | --- | --- | --- |
| Anthropic `web_search`（实测） | $10 / 1000 次 + 每次约 10k 输入 token；2 次搜索的一轮 $0.022，5–7 s | 最小：和现在的 DeepSeek 搜索一样加一个服务端工具 | 回复前会带一句英文开场（“I'll look up …”）；Bedrock 不支持 |
| 自建工具 + Brave Search API | $5 / 1000 | 服务端代理一个 `web_search` 客户端工具 | 结果长度自己控，token 更少 |
| 自建工具 + Exa / Tavily | $7 / $8 per 1000 | 同上 | 返回清洗好的正文 |
| 自建工具 + Serper / Parallel | 约 $1 / 1000 | 同上 | Serper 只给搜索结果页，不给正文 |
| OpenRouter web 插件（Exa） | $0.007 / 次 | 请求加 `plugins` | 每次请求都搜，不是模型自己决定，不适合记账对话 |

第三方价格取自各家比价文章，未逐一核对官网：[OpenRouter web search](https://openrouter.ai/docs/guides/features/plugins/web-search)、[搜索 API 成本对比](https://apicostcalc.com/web-search-api-cost-calculator.html)、[Brave 取消免费层](https://www.implicator.ai/brave-drops-free-search-api-tier-puts-all-developers-on-metered-billing/)。

## 结论与下一步

继续用 deepseek-flash。Haiku 5.5 省下的 29% 是每段对话约 $0.005，换来的是首字变慢、记账链接变差、没有联网搜索。

若要再试 Haiku，按顺序：

1. ~~effort 设为 `low`~~ 已试：更慢，见上文
2. ~~关掉 thinking~~ 已试：首字 1.3 s，但小票、客人、请客崩了
3. 直连 Anthropic API 复测一次速度，排除 OpenRouter 对 `thinking` 参数的处理和 429 限流
4. 仍不达标就维持 deepseek-flash；确定要换时，设 `AGENT_CONTEXT_WINDOW=100000`，并接入 Anthropic `web_search`

## 测试配置与复现

两边跑的是同一套 Harness 代码和提示词，2026-10-08 同时跑。

|  | deepseek-flash | Haiku 5.5 |
| --- | --- | --- |
| 接入 | DeepSeek 直连 `https://api.deepseek.com/anthropic` | OpenRouter `https://openrouter.ai/api`（上游 Claude Platform on AWS） |
| API | `anthropic-messages` | `anthropic-messages` |
| thinking | 开（DeepSeek 默认） | 开（adaptive，effort 默认 `medium`） |
| 联网搜索 | 有 | 无 |
| 上下文窗口 | 1M | 100k（`EVAL_CONTEXT_WINDOW=100000`） |

结果在 `Packages/Harness/evals/results/2026-10-08-haiku55-vs-dsflash/summary.md`，原始数据在同目录的 `2026-10-08-{dsflash,haiku55}-*/`。从 `Packages/Harness` 复现：

```sh
# Haiku 5.5
EVAL_API_KEY=<openrouter key> EVAL_MODEL=anthropic/claude-haiku-5.5 \
  EVAL_BASE_URL=https://openrouter.ai/api EVAL_PROVIDER=openrouter EVAL_CONTEXT_WINDOW=100000 \
  node --env-file=evals/.env evals/<eval>.ts <结果目录或 raw.json>
# deepseek-flash
node --env-file=evals/.env evals/<eval>.ts <结果目录或 raw.json>
# 速度与成本
node evals/cache-bench-speed.ts evals/results/2026-10-08-{dsflash,haiku55}-cache-bench/raw.json
```
