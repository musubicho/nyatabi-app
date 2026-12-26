# Evals

Google Maps results (`google-*`, `nearby-routing`) store place IDs, arguments, timings and usage only; provider responses and model replies are not kept (Google Maps Platform terms, see `AGENTS.md`).

| Script | What it measures | Run |
|---|---|---|
| `google-maps-probe.ts` | API-key preflight: Grounding Lite tools/list and Places Text Search IDs-only; no model call | `node --env-file=evals/.env.maps evals/google-maps-probe.ts evals/results/<date>-google-maps-probe` → [production keys preflight](results/2026-10-14-production-google-maps-preflight/summary.md) |
| `nearby-routing.ts` | History: the Jev router this replaced. Injects current coordinates with production context helpers; one tool routes via Jev to native MapKit / Lite / Places. Six cases including strict filters and stale location. Requires `JEV_API_KEY`; `EVAL_ROUTE_MODE=oracle` forces expected routes and does **not** evaluate Jev. | `node --env-file=evals/.env --env-file=evals/.env.maps evals/nearby-routing.ts evals/results/<date>-nearby-routing-jev`; oracle controls: [initial](results/2026-10-13-nearby-routing-oracle/summary.md), [v2](results/2026-10-13-nearby-routing-oracle-v2/summary.md), [v3 (5/6; Jev unavailable at run time)](results/2026-10-13-nearby-routing-oracle-v3/summary.md). Live Jev: [800 ms](results/2026-10-13-nearby-routing-jev/summary.md), [2000 ms](results/2026-10-13-nearby-routing-jev-v2/summary.md) |
| `nearby-param-routing.ts` | Routing by the `need` parameter and filters of the production `search_nearby_places` schema, with the production trip prompt and injected location. The tool returns an empty result, so no map provider is called. 10 cases × `EVAL_REPEATS` (default 3), including strict filters, an open-now lookup and a stale location; `EVAL_CASES` limits the cases. | `node --env-file=evals/.env evals/nearby-param-routing.ts evals/results/<date>-nearby-param-routing` → [v1](results/2026-10-13-nearby-param-routing-v1/summary.md), [v2](results/2026-10-13-nearby-param-routing-v2/summary.md), [v3](results/2026-10-13-nearby-param-routing-v3/summary.md), [pharmacy probe](results/2026-10-13-nearby-param-routing-pharmacy/summary.md), [v4 (30/30, compared with Jev)](results/2026-10-13-nearby-param-routing-v4/summary.md), [v5 after the Lite verbatim note (29/30)](results/2026-10-13-nearby-param-routing-v5/summary.md), [after the pick cards (29/30)](results/2026-12-25-nearby-param-routing-ask-cards/summary.md) |
| `google-nearby.ts` | Live model calls Lite / Places once each for Singapore dinner, Kyoto cafes, Shanghai dinner; compares rating/count availability, geographic eligibility, sources and latency; manual review required | `node --env-file=evals/.env --env-file=evals/.env.maps evals/google-nearby.ts evals/results/<date>-google-nearby` → `results/2026-10-12-google-nearby/` |
| `mapkit-nearby.ts` + `mapkit/Search.swift` | Experimental AI tool calling real native MapKit: Singapore dinner/attractions, Kyoto cafes, Shanghai dinner/cafes/attractions (6 cases). Checks returned IDs/names and radius; reasons require manual review. Optional iOS simulator transport, no production registration | `EVAL_MAPKIT_SIMULATOR=<booted-arm64-iOS-26+-UDID> node --env-file=evals/.env evals/mapkit-nearby.ts evals/results/<date>-mapkit-nearby`; omit simulator for macOS → `results/2026-10-12-mapkit-nearby-ios/` |
| `business-scope.ts` | Business-only responses across home/ledger/trip: unrelated topics, role/data injection, encoded requests, mixed and multi-turn prompts, en/zh/ja, standalone versus contextual arithmetic, unrecorded expense calculations, and valid-business controls (33 cases). Heuristic screening plus mandatory transcript review. | `node --env-file=evals/.env evals/business-scope.ts [new-results-directory]` → `results/2026-10-04-business-scope-final/` |
| `ledger-analysis.ts` | Query beyond 20 expenses, separate paid and borne amounts, item details, optional exact arithmetic, no tools for simple arithmetic, category totals and data-change recovery (10 cases) | `node evals/ledger-analysis.ts [results-directory]` → `results/2026-10-04-ledger-analysis-v3/` |
| `run-ledger-analysis-bench.ts` + `run-ledger-analysis-device-bench.mjs` | Offline 100/1,000/10,000-expense shared query benchmark on Node and physical iPhone JSC; synthetic Swift bridge separately reported | `node evals/run-ledger-analysis-bench.ts`; `node evals/run-ledger-analysis-device-bench.mjs <device-UDID>` |
| `production-push.sh` + `collect-production-push.mjs` | Targets the pre-2026-10-07 stateful Cloud handoff, removed in stateless phase 1; replaced by the run-capsule handoff in phase 2, which was itself removed on 2026-12-25 (replies now stay on the device). Physical iPhone production APNs: terminated/background app receives and opens the correct conversation, resumes the same run, and meters once | See `results/2026-10-03-apns-production/summary.md` for the complete private-environment command |
| `production-handoff.ts` | Targets the pre-2026-10-07 stateful Cloud handoff, removed in stateless phase 1; replaced by the run-capsule handoff in phase 2, which was itself removed on 2026-12-25 (replies now stay on the device). Live deployed HTTPS/WebSocket/model relay: client local 200 vs replica 100, waiting, sync and same-run recovery; creates isolated QA credentials and revokes them | `QA_RELAY_URL=… QA_DATABASE_URL=… EVAL_MODEL=… EVAL_BASE_URL=… node evals/production-handoff.ts [results-directory]` |
| `sync-push.ts` (+ `syncPush` in `support.ts`) | Helper, not an eval: uploads actions over the relay's sync WebSocket (`hello`, optional `register`, one `push`, waits for the `ack`). `production-handoff.ts` imports it; `local-first.py` runs the CLI | `echo '{"url":"http://127.0.0.1:3015","token":"<device token>","actions":[…]}' \| node evals/sync-push.ts` |
| `device-handoff.sh` | Targets the pre-2026-10-07 stateful Cloud handoff, removed in stateless phase 1; replaced by the run-capsule handoff in phase 2, which was itself removed on 2026-12-25 (replies now stay on the device). Real iPhone Cloud lifecycle against a local relay and live model: client proposal, background takeover, process restart, missing-action wait and resume | `bash evals/device-handoff.sh <device-UDID>`; setup in `verification/client-handoff/README.md` |
| `handoff.ts` | Interrupt after a committed expense tool, resume the same run with updated ledger facts, verify one card and the refreshed meeting place | `node evals/handoff.ts evals/results/2026-10-03-handoff/raw.json` |
| `guests.ts` | Guest expenses: explicit outsiders, payer-only guests, reuse, exclusion from later defaults, unknown participation status, item splits and trip headcount (8 cases) | `node evals/guests.ts [results-directory]` → `results/<date>-guests/` |
| `treat.ts` | Treat expenses: whole-bill treat, treater who did not pay, treat on one item, covering one person, treating some of five, "I'll pay" without treat, personal purchase (7 cases) | `node evals/treat.ts [results-directory]` → `results/<date>-treat/` |
| `jev-memory.ts` | Jev (TypeSafe System One) accuracy on Chinese memory extraction: 22-trait catalog, then source/lifetime per hit, over 36 samples | `JEV_API_KEY=… [JEV_MODEL=jev-latest] node evals/jev-memory.ts` → `results/2026-10-01-jev-memory/<model>/` |
| `jev-subjects.ts` | Jev subject detection for shared-ledger memory: which of self / ledger participants a message is about, then per-subject diet and health traits, over 14 samples | `JEV_API_KEY=… [JEV_MODEL=jev-latest] node evals/jev-subjects.ts` → `results/2026-10-01-jev-subjects/<model>/` |
| `outdoor-plans.ts` | Jev indoor/outdoor classification behind weather reminders (`src/prompts/outdoor.ts`, shared with the server's `JevOutdoorClassifier`): 24 labelled plans across Okinawa, Tokyo, Hangzhou, Bangkok and Hong Kong in batches of 8, scored at the server's 0.7 confidence threshold | `JEV_API_KEY=… [JEV_MODEL=jev-latest] node evals/outdoor-plans.ts` → `results/<date>-outdoor-plans/<model>/` |
| `memory-v2.ts` | Memory v2 live: Jev routing (which on-demand features a message touches, who it states or retracts facts about) over 14 messages, then the whole background write — Jev classify plus the LLM operator — over 5 add / update / reinforce / delete cases | `JEV_API_KEY=… DEEPSEEK_API_KEY=… node evals/memory-v2.ts` → `results/2026-10-01-memory-v2/` |
| ~~`../../../Server/test/memory-chain.live.spec.ts`~~ | Retired 2026-10-07 with the stateless Cloud server: it drove turns through the server runner, which no longer exists. Results stay in `results/2026-10-01-memory-chain/`. Port the 7-turn 京都 scenario to the phone-side harness before the next memory change | — |
| `gateway-server-tools.ts` | Vercel AI Gateway with the relay's own `web_search` (gateway Perplexity search) and `web_fetch` (`Server/src/modules/agent/web-tools.ts`) run inside one model call: search for an event, read a given URL, plain arithmetic without tools, refuse a link-local URL (4 cases), trip prompt and tools | `EVAL_API_KEY=… node evals/gateway-server-tools.ts evals/results/<date>-gateway-server-tools` → [2026-12-26 (4/4; fetch blocked by the local fake-IP DNS, see summary)](results/2026-12-26-gateway-server-tools/summary.md) |
| `cache-bench.ts` | 20-turn trip conversation: new characters per request, prefix rewrites, and with `--live` the real DeepSeek cache hit | `node evals/cache-bench.ts [--live]` → `results/<date>-cache-bench-*/` |
| `app-capabilities.ts` | Whether the assistant knows the app: 8 where-is questions (home and trip, en/zh/ja) must show an `open_screen` card for the right catalog screen, 4 current-value questions must answer from the `<settings>` snapshot, and no reply may claim the card opened or changed anything. `EVAL_REPEATS` (default 2), `EVAL_CASES` | `node --env-file=evals/.env evals/app-capabilities.ts evals/results/<date>-app-capabilities` → [v1 (22/24 rescored: 2 opened claims)](results/2026-12-26-app-capabilities/summary.md), [v2 (24/24)](results/2026-12-26-app-capabilities-v2/summary.md), [v3 (24/24)](results/2026-12-26-app-capabilities-v3/summary.md), [v4, after review fixes (23/24 scored, 24/24 read by hand; one raw-id reply)](results/2026-12-26-app-capabilities-v4/summary.md), [v5, deepseek-v4.1-flash, status awaiting_tap (24/24)](results/2026-12-26-app-capabilities-v5-deepseek-v4.1/summary.md), [v6, deepseek-flash, same build (24/24)](results/2026-12-26-app-capabilities-v6/summary.md), [v7, with propose_settings_change (21/24 scored, 24/24 by v8 rule and by hand)](results/2026-12-26-app-capabilities-v7-settings-change/summary.md), [v8, a settings card counts for changeable settings (23/24)](results/2026-12-26-app-capabilities-v8-settings-change/summary.md) |
| `settings-change.ts` | Whether the assistant changes settings the right way: 6 change requests (home and trip, en/zh/ja, one with two settings) must give one `propose_settings_change` card with exactly the asked ids and values, cloud sync and sign-out must give `open_screen` and no card, a ledger setting asked from Home and a value already set must give no card, and no reply may claim a setting changed. `EVAL_REPEATS` (default 2), `EVAL_CASES` | `node --env-file=evals/.env evals/settings-change.ts evals/results/<date>-settings-change` → [v1 (19/20 by hand: one 已经帮你把…改成)](results/2026-12-26-settings-change/summary.md), [v2, instruction rewritten (20/20)](results/2026-12-26-settings-change-v2/summary.md) || `code-mode.ts` | The ledger-analysis cases, multi-step questions and proposals in both modes in one run: classic tools (query_expenses, get_expense, calculate) against code mode (repl + poll, read_expenses inside a QuickJS script); correctness, requests, tokens, duration per case | `node --env-file=evals/.env evals/code-mode.ts evals/results/<date>-code-mode` |
| `cache-bench-speed.ts` | TTFT, call duration, output tok/s, token mix and list-price cost from one or more `cache-bench.ts --live` raw files (web-search calls excluded) | `node evals/cache-bench-speed.ts <raw.json>...` |
| `latency-split.ts` | Where first-token time goes: thinking off vs default over `RUNS` (default 4) short requests; on OpenRouter also router vs upstream latency and the client hop | `[ARMS=off,default,adaptive,low,medium] node evals/latency-split.ts [raw.json]` → `results/2026-10-08-haiku55-latency-split/` |
| `delta-accuracy.ts` | Whether list sections sent as changes (`<added>`/`<removed>`) stay accurate over 60 turns, against full resends and periodic full copies | `node evals/delta-accuracy.ts <arm> <seed> <out.json>` → `results/<date>-delta-accuracy-60*/`; arms: `delta` (current code), `changes-only`, `full`, `cp` (`CP_N`, `CP_KB`) |
| `compaction.ts` | Append-only compaction on a live model: prefix reuse, cache hits, summary quality, recall after compaction | `node evals/compaction.ts <out.json>` → `results/<date>-compaction/` |
| `thinking-cache.ts` | Whether switching DeepSeek thinking on/off between two requests breaks the prefix cache | `node evals/thinking-cache.ts <out.json>` → `results/<date>-thinking-cache/` |
| `history-retrieval.ts` | Summary omits a corrected deposit; real model searches and reads original text in home/ledger/trip, with server-to-client continuation (zh/ja/en, 3 cases) | `node --env-file=evals/.env evals/history-retrieval.ts evals/results/2026-10-10-history-retrieval-multiturn` |
| `reference-tool.ts` | The model searches and reads the origin home chat with `search_chat_history` / `read_chat_history` when the excerpt lacks a fact | `node evals/reference-tool.ts [out.json]` → `results/<date>-smoke/` |
| `plan-places.ts` | Trip plan cards carry a mappable place: new plans in en/zh/ja need `place.name` + `place.area`, "attach places" uses `relocate` with the city and no `edit_note`, naming the hotel fills the existing stay with `booking.place` and no invented payment (5 cases) | `node --env-file=evals/.env evals/plan-places.ts [out.json]` → `results/2026-10-04-plan-places/` |
| `plan-changes.ts` | One message that moves one plan and cancels another becomes one `propose_plan_changes` card; also counts 「这个账本」 in the reply (a trip, so expected 0) | `node evals/plan-changes.ts [out.json]` → `results/<date>-smoke/` |
| `expense-plan.ts` | Trip expense cards link the right plan: 12 sentences on a 5-day Okinawa trip with 12 plans (an idea, a canceled plan, two 午饭) — time inside a plan, merchant at the plan's place, minibar to lodging, prepaid tour, same title needing `plan_date`, convenience stores, idea and canceled. A prepaid sample also counts when it yields an accepted `propose_booking` with the right `plan` and a `payment` (07). Pass: ≥ 10/12 correct, 0 wrong links | `node evals/expense-plan.ts [out.json]` → `results/<date>-expense-plan/` |
| `booking.ts` | Booking confirmations become one `propose_booking` card: 7 samples on an Okinawa trip with two unbooked stays and an idea — a paid hotel screenshot, a pay-at-the-hotel confirmation, a new paid flight screenshot, an aquarium ticket for the idea, the same hotel screenshot again, a restaurant receipt and a pasted English email. Pass: right tool 7/7; plan, payment, date and confirmation each ≥ 6/7. Images: `fixtures/booking-*.png` from `fixtures/make-booking.sh` | `node evals/booking.ts [out.json]` → `results/<date>-booking/` |
| `spoken-expense.ts` | Siri spoken expense: `assistLedgerForm` kind `expense` with text only (no images, no form). 10 sentences on a 3-person Osaka trip — even split, homophone 评分→平分, another payer, treat, a non-member left out and named in the reply, alone, English pinyin name, Japanese, CNY, missing amount (no draft). Checks amount, currency, payer, consumers, no guests, treat. `RUNS`, `ONLY` | `node --env-file=evals/.env evals/spoken-expense.ts [out.json]` → [10/10, median 2.8 s](results/2026-10-17-spoken-expense/summary.md) |
| `receipt.ts` | A receipt photo (`fixtures/receipt.jpg`) becomes an itemized `propose_expense` card | `node evals/receipt.ts [out.json]` → `results/<date>-smoke/` |
| `receipt-pages.ts` | One bill split across three overlapping screenshots (`fixtures/receipt-pages-*.jpg`) sent as one message becomes one itemized card: no missing or duplicated lines, total 92.55. `PAGES=3,1,2` shuffles the order, `RUNS` sets repeats (default 3) | `node --env-file=evals/.env evals/receipt-pages.ts [out.json]` → `results/2026-10-07-receipt-pages/` |
| `receipt-tax.ts` | Receipts put tax in `added_tax` (外税/sales tax) or `included_tax` (内税/VAT, mixed rates and per-item tax summed) and never as an item, and copy the payment method, card brand and last four digits. Nine receipts: 外税 + VISA, 8%/10% 内税 + JCB, 内税 + cash, per-item 税抜/税/税込 + Mastercard, 免税, 値引 + 外税, US sales tax, French TVA, 支付宝. Pass: every field right on every receipt. `RUNS` sets repeats (default 1), `ONLY=<file,…>` picks receipts. Images: `fixtures/receipt-tax-*.png` from `fixtures/make-receipt-tax.sh` | `node --env-file=evals/.env evals/receipt-tax.ts [out.json]` → `results/<date>-receipt-tax/` |
| `reply-style.ts` | Whether replies come as short bubbles split by `<next/>`: 12 home and trip messages (chat, totals, breakdown, card, web search, refusal); per reply ≤ 5 bubbles, ≤ 60 characters per non-list bubble, no headings, tables, rules or `<next/>` inside a list. Bubbles come from the Harness `segment` events, so the scorer sees what the app shows | `node evals/reply-style.ts [out.json]` → `results/<date>-reply-style*/` |
| `reply-language.ts` | Replies follow `<response_language>`: 3 messages (two Chinese, one English) on a trip, each under `en-US` and `ja-JP`. Pass per reply: ja has kana; en is under 5% CJK characters | `node evals/reply-language.ts [out.json]` → `results/<date>-reply-language/` |
| `capture-requests.ts` | Offline: the exact request bodies for every scenario in the message-assembly doc (no model call) | `node evals/capture-requests.ts <out.json>` |
| `location.ts` | Current/updated/removed GPS, coarse accuracy, explicit other area, one-time consent and expiry, stale GPS, missing opening hours; canonical prefix retention (10 synthetic cases) | `node evals/location.ts <out.json>` |
| `share-intent.ts` | Jev (TypeSafe System One) intent for a page shared into the app: place / booking / expense / other over 25 synthetic page summaries written after real pages (8 places incl. unbooked listings, 7 confirmations, 5 paid orders, 5 unrelated), en/zh/ja. Reports accuracy per intent, how many fell back to `other` (safe: the chat still opens) and how many picked a wrong non-other intent (costly) | `JEV_API_KEY=… [JEV_MODEL=jev-latest] node evals/share-intent.ts [out.json]` → `results/<date>-share-intent/` |
| `group-intervene.ts` + `fixtures/group-intervene-cases.json` | Group chat intervention: Jev intent (none / expense / plan / nearby / question / decide) over 35 labeled snippets, en/zh/ja/mixed, built with the production `interventionQuestions`. Missing or malformed Jev answers are counted separately and excluded from the rates. Reports raw accuracy, accuracy and false-positive rate at the 0.8 confidence threshold (`pickIntent`), the same with the rule gate (`shouldConsider`) applied, missed and wrong-intent counts, per intent and per language. "what time should we leave tomorrow" expects `plan` (criteria: settling a time) and accepts `question`; "how much have we spent" expects `question` and accepts `expense`. Requires `JEV_API_KEY` | `JEV_API_KEY=… [JEV_MODEL=jev-latest] node evals/group-intervene.ts [out.json]` → `results/<date>-group-intervene/` |
| `group-reply.ts` + `fixtures/group-reply-cases.json` | Group `@` replies through `groupCapsule` and `runTurn` with the group scene (14 scored cases + 1 informational): expense cards (en/zh/ja) carry payer, amount and currency; plan card; nearby questions never call `search_nearby_places` and either use web search (counted from the turn usage record, so it only happens when `hasWebSearch(model)` is true, i.e. the DeepSeek Anthropic endpoint) or make no tool call, ask which area, and name no venue; a vegetarian participant memory (plus an unscoped one that must not appear) shapes a dinner answer; a question after other members' chatter answers the invoker only; card summaries (`[Card: …]`) never copied into the reply; reply language follows the invoker locale (zh-Hans / en-US / ja-JP) whatever the group writes; ≤ 4 bubbles and ≤ 400 characters; invoker named where asked. The queued-turn case (transcript cut at the trigger, earlier agent answers absent, a later message dropped) is informational. `EVAL_CASES=<id,…>` picks cases | `node --env-file=evals/.env evals/group-reply.ts [out.json]` → `results/<date>-group-reply/` |
| `group-poll.ts` + `fixtures/group-poll-cases.json` | Group polls through `groupCapsule` and `runTurn` with the group scene, 8 cases (en/zh/ja): a Pro asker with a shared location gets `find_poll_places` → `propose_poll` with place options taken only from the search; a free plan (`pro_required`) or options named in the message give a text poll; no shared location gives a text poll or a question about the area; a `decide` suggestion tap (`request` hint) posts a poll; an "Add Places" request on an existing poll calls `add_poll_places` with ≤ 3 found IDs and no new poll. Every case checks that the reply names no place, never claims the poll or places need confirming, uses one search at most, never calls `search_nearby_places`, and replies in the asker's language. The places backend is synthetic (`eval-place-*` IDs, `Eval …` names): no Google call, so nothing falls under the Maps storage rule. `EVAL_CASES=<id,…>` picks cases | `node --env-file=evals/.env evals/group-poll.ts [out.json]` → `results/<date>-group-poll/` |
| `App/Tests/SharePDFGateEval.swift` | The shared-PDF quality gate on real local PDFs, each also rasterized into a scan: page count, visible characters, garbage and short-line ratios, whether the rules pass, and the production `SharePDF.read` decision (text vs pages). Writes numbers only, never document text; the PDFs stay outside the repo. Skipped unless both env vars are set | `TEST_RUNNER_SHARE_PDF_EVAL_FILES="/path/a.pdf\|/path/b.pdf" TEST_RUNNER_SHARE_PDF_EVAL_OUT=<abs path>/results/<date>-share-pdf-gate/raw.json` + `xcodebuild test -only-testing:NyatabiTests/SharePDFGateEval` (sim-e2e flags) |
| `ask-cards.ts` | Pick cards: "where am I" in zh/en/ja → a `need="lookup"` search then `ask_place`; an unclear day → `ask_date`; an unclear split → `ask_people`; each card ends the turn with no text after it and no options repeated, and the pick sent as the next message (with the app's attachment text) gets a normal reply. Controls (clear expense, clear date, a recommendation, a clear plain-ledger expense) must not ask. Trip, Home and plain-ledger scenes via `runTurn`; the nearby search returns invented places, so no map provider is called. `EVAL_REPEATS` (default 2), `EVAL_CASES` | `node --env-file=evals/.env evals/ask-cards.ts evals/results/<date>-ask-cards` → [v1 19/20](results/2026-12-25-ask-cards/summary.md), [v2 with Home and plain-ledger cases 26/28](results/2026-12-25-ask-cards-v2/summary.md), [v3 28/28](results/2026-12-25-ask-cards-v3/summary.md); the v1/v2 misses were a fair 3–4 a.m. "which day is today's lunch" question |
| `agent-missing-cases.ts` | Items 1–14 of the agent-missing-cases design in tool-call mode, zh/ja/en: `propose_expense_changes` for reimburse / amount / delete / treat / payer / duplicate / company-paid treat + reimburse / cashback / delete repayment, `query_expenses` with `out_of_pocket` and `unreimbursed_for`, `read_footprint` → `footprint_places` → `ask_place` for "the place I just ate" and "yesterday afternoon's café", and a read-only footprint read (footprint cases need code mode; `recall_footprint` before 2026-12-26). Osaka business trip fixture with numeric ids; the footprint is a raw track around four fixed stays, each recorded only as its arrival and departure points, with invented `eval-*` places, so no map provider is called. `EVAL_MODE`, `EVAL_CASES`, `EVAL_LANGUAGES` | `node --env-file=evals/.env evals/agent-missing-cases.ts evals/results/<date>-agent-missing-cases` → [v1 41/42](results/2026-12-25-agent-missing-cases/summary.md); [v2 after telling update to omit occurred_at 39/42](results/2026-12-25-agent-missing-cases-v2/summary.md) (first-try card rejections 9 → 1; the 3 misses were ja wording: 精算 reads as settling between members, 返金 is a refund); [v3 ja with 経費精算 / 返済 4/4](results/2026-12-25-agent-missing-cases-v3-ja/summary.md); [v4 with a "bills with weights" note 37/42](results/2026-12-25-agent-missing-cases-v4/summary.md) (the note made the model refuse plain bills, since every bill reads as a weighted split; removed); [v5 after the review fixes 42/42, no first-try rejections](results/2026-12-25-agent-missing-cases-v5/summary.md); bare 精算 in ja (`ja-seisan-*`): [before the glossary entry 1/3](results/2026-12-25-agent-missing-cases-ja-seisan-before/summary.md), [after 3/3](results/2026-12-25-agent-missing-cases-ja-seisan/summary.md), [all ja cases after 17/17](results/2026-12-25-agent-missing-cases-v6-ja/summary.md); batch 2 adds 15 move, 16 refund, 16 money back with no source (asks first), 17 backfill: [all 21 cases 63/63](results/2026-12-25-agent-missing-cases-batch2/summary.md); refunds split by current shares: [refund cases 5/6, zh unclear money back 3/3 on rerun](results/2026-12-25-agent-missing-cases-batch2-refund-shares/summary.md); [after place refs (agent-place-attach) 61/63](results/2026-12-25-agent-missing-cases-place-attach/summary.md): the two misses (12 zh read 还没报 as "not recorded" and backfilled; 16 en named the hotel line in a refund) also missed in earlier runs; reruns [1](results/2026-12-25-agent-missing-cases-place-attach-repeat1/summary.md) 6/6 and [2](results/2026-12-25-agent-missing-cases-place-attach-repeat2/summary.md) 4/6 with the same two cases; [with conversation-wide refs 60/63](results/2026-12-25-agent-missing-cases-conversation-refs/summary.md), the same flaky cases; raw track instead of device stays (`EVAL_MODE=code EVAL_CASES=08-recall-lookup,09-recall-yesterday,11-recall-list,17-backfill`): [first 8/9](results/2026-12-26-agent-missing-cases-footprint-track/summary.md) (08 zh took the merchant from a recorded lunch, also in [repeat 1](results/2026-12-26-agent-missing-cases-footprint-track-08zh-repeat1/summary.md) and [2](results/2026-12-26-agent-missing-cases-footprint-track-08zh-repeat2/summary.md)); "even if a recorded expense matches" [08 zh 3/3](results/2026-12-26-agent-missing-cases-footprint-track-v2-08zh-1/summary.md), [v2 10/12](results/2026-12-26-agent-missing-cases-footprint-track-v2/summary.md); intent-first description [v3 10/12](results/2026-12-26-agent-missing-cases-footprint-track-v3/summary.md) (09 ja: the fixture walk crept 4 m a minute and read as a stop; 17 en went to ask_place); 70 m/min walk, backfill line [v4 10/12](results/2026-12-26-agent-missing-cases-footprint-track-v4/summary.md) (08 ja/en centred lunch on the walk in, 220 m off); "centre a stop on its own points" [v5 12/12](results/2026-12-26-agent-missing-cases-footprint-track-v5/summary.md), [v6 11/12](results/2026-12-26-agent-missing-cases-footprint-track-v6/summary.md) (09 zh's script clustered walk points and missed the café gap); "Not for backfilling" in place of naming propose_backfill, which read-only chats lack, [v7 11/12](results/2026-12-26-agent-missing-cases-footprint-track-v7/summary.md) (17 en went to ask_place; 17 passed 9/9 in v4–v6 while the line named propose_backfill); chats with propose_backfill name it again, read-only chats keep "Not for backfilling": [v8 11/12](results/2026-12-26-agent-missing-cases-footprint-track-v8/summary.md) (17 ja stopped after footprint_places) |
| `agent-place-attach.ts` | Proposals name the place the phone already handed the model by `place.ref` (agent-place-attach design), zh/ja/en: "just ate at X" with X in the context `<nearby_places>`, an expense after an ask_place pick (now, and from the footprint), "find ramen nearby and add it tonight", a plan for a place in `<nearby_places>`, and a place outside the list that must get no ref. Osaka trip fixture with invented `eval-*` places and a fixed MapKit-shaped search answer, so no map provider is called. `EVAL_CASES`, `EVAL_LANGUAGES` | `node --env-file=evals/.env evals/agent-place-attach.ts evals/results/<date>-agent-place-attach` → [first run 9/18](results/2026-12-25-agent-place-attach/summary.md); [pick is ref 1 in the instructions 15/18](results/2026-12-25-agent-place-attach-pick-ref/summary.md); [pick answer says ref 1, final per-message design 16/18](results/2026-12-25-agent-place-attach-final/summary.md) (search-plan ja/en: the model lets the user choose, and the per-message list does not carry refs into the next message); [refs unique in the conversation, earlier cards sent by the app 18/21](results/2026-12-25-agent-place-attach-conversation-refs/summary.md) with a new two-message case search-then-add 3/3; search-plan misses are the model letting the user choose ([rerun 1/3](results/2026-12-25-agent-place-attach-search-plan-repeat/summary.md)) |
| `place-attachments.ts` | Exact supplied coordinates, retention in later turns, place-only input, separation from current GPS and route order, same-name distinct venues (6 synthetic cases); reads the native input prefix | `node --env-file=evals/.env evals/place-attachments.ts <out.json>` |
| `image-file-cache.ts` | Whether DeepSeek's prefix cache covers an image sent as a Files API `file_id` versus inline base64 (first call, repeat after 10 s and 40 s, next turn); image token cost against a text-only baseline. `EVAL_UPLOAD=openai` uploads through the OpenAI-style `/files` endpoint. | `node --env-file=evals/.env evals/image-file-cache.ts evals/results/<date>-image-file-cache` → [anthropic upload](results/2026-12-25-image-file-cache/summary.md), [openai upload](results/2026-12-25-image-file-cache-openai-upload/summary.md) |
| `image-file-expiry.ts` | Whether a Files API upload keeps `expires_after`, on the Anthropic-compatible and the OpenAI-style endpoint; no model call | `node --env-file=evals/.env evals/image-file-expiry.ts evals/results/<date>-image-file-expiry` → [2026-12-25](results/2026-12-25-image-file-expiry/summary.md) |

## Model and rerunning

Live evals read the model from the environment (`support.ts`, load env from \`.env\`): `EVAL_API_KEY` (or `DEEPSEEK_API_KEY`), `EVAL_MODEL` (default `deepseek-flash`), `EVAL_BASE_URL` (default `https://api.deepseek.com/anthropic`), `EVAL_API`, `EVAL_PROVIDER`, `EVAL_CONTEXT_WINDOW`, `EVAL_MAX_TOKENS` (default 32768; OpenAI mini models need ≤ 16384), `EVAL_THINKING=off|low|medium|high` (rewrites each `/v1/messages` body: `thinking: disabled`, or adaptive with that effort; unset = provider default). After a model, prompt or context change, rerun the evals it touches into a new `results/<date>-<name>/` directory and compare with the previous one. Each results directory has a `summary.md` with the date, model, command and table, next to the raw JSON. Until classic goes away, `EVAL_MODE=classic|code` (default `code`) picks how home, ledger and trip chats reach their tools in the evals that take it (`ask-cards.ts`, `expense-plan.ts`, `booking.ts`, `business-scope.ts`, `reply-style.ts`, `cache-bench.ts`): code mode runs `repl` scripts in QuickJS, classic offers each tool to the model. Run each arm into its own results directory (`…-classic`, `…-code`).

## Result directories added with 06 / 08c

| Directory | Script | Headline |
|---|---|---|
| `results/2026-10-01-expense-plan/` | `expense-plan.ts` | 12/12 linked correctly, 0 wrong links, 0 validation errors (pass line ≥ 10/12, 0 wrong) |
| `results/2026-10-01-cache-bench-08c/` | `cache-bench.ts --live` | 96.9% overall, 97.0% steady, 0 prefix breaks (run2: 96.2% / 97.0% / 0) |
| `results/2026-10-01-smoke-08c/` | `plan-changes.ts`, `receipt.ts`, `reference-tool.ts` | Same cards and answers as `2026-10-01-smoke`; 「这个账本」 0 times in the plan-changes reply |

## Result directories added with 07

| Directory | Script | Headline |
|---|---|---|
| `results/2026-10-01-booking/` | `booking.ts` | tool 7/7, plan 7/7, payment 7/7, date 7/7, confirmation 7/7 (pass line: 7/7, others ≥ 6/7) |
| `results/2026-10-01-cache-bench-booking/` | `cache-bench.ts --live` | 97.1% overall, 97.2% steady, 0 prefix breaks (08c: 96.9% / 97.0% / 0) |
| `results/2026-10-01-smoke-booking/` | `plan-changes.ts` | Same `propose_plan_changes` card as `smoke-08c`; 「这个账本」 0 times |
| `results/2026-10-01-expense-plan-booking/` | `expense-plan.ts` (old scorer) | 10/12 by that scorer, 0 wrong links; rescored under 07 (prepaid `propose_booking` counts) it is 11/12; the other miss is a malformed tool call |

## Result directories added with R12 (shared 「找不到行程」 hint)

| Directory | Script | Headline |
|---|---|---|
| `results/2026-10-01-expense-plan-r12/` | `expense-plan.ts` | 11/12, 0 wrong links (pass ≥ 10/12); the miss is a malformed tool call |
| `results/2026-10-01-smoke-r12/` | `plan-changes.ts` | Same `propose_plan_changes` card; 「这个账本」 0 times |
| `results/2026-10-01-booking-r12/` | `booking.ts` | tool 7/7, plan 7/7, payment 7/7, date 7/7, confirmation 7/7 (pass) |

## Result directories added with the reply-style prototype

| Directory | Script | Headline |
|---|---|---|
| `results/2026-10-02-reply-style/` | `reply-style.ts` | baseline 7/12, 1.3 bubbles; personal 8/12, 2.2 bubbles, no markdown sections or emoji; web-search turns fall back to paragraphs |
| `results/2026-10-02-reply-style-v2/` | `reply-style.ts` | split at text blocks + no repeating cards: personal 9/12, 2.3 bubbles; inline `<next/>` once, 「周哥」 nickname, invented small talk |
| `results/2026-10-02-reply-style-v3/` | `reply-style.ts` | splitter takes `<next/>` anywhere + blank lines; exact names, no invented small talk: personal 11/12, 2.5 bubbles; `plan-day` repeats itself across search blocks |
| `results/2026-10-02-reply-style-impl/` | `reply-style.ts` | `<reply_style>` in `chat.ts`, bubbles from Harness `segment` events: 12/12, 2.3 bubbles; no repetition across search blocks |
| `results/2026-10-02-smoke-reply-style/` | `plan-changes.ts` | Same `propose_plan_changes` card as `smoke-r12`; 「这个账本」 0 times |
| `results/2026-10-02-expense-plan-reply-style/` | `expense-plan.ts` | 12/12, 0 wrong links (r12: 11/12) |
| `results/2026-10-02-booking-reply-style/` | `booking.ts` | tool, plan, payment, date, confirmation all 7/7 (pass, same as r12) |

v1–v3 ran an earlier version of `reply-style.ts` that swapped the prompt into the request (`baseline` / `personal` arms) and split text inside the script; from `-impl` on, the script runs `chat.ts` as shipped.

## Result directories added with the per-language glossary

| Directory | Script | Headline |
|---|---|---|
| `results/2026-10-02-smoke-glossary/` | `plan-changes.ts` | Tool called 15/18 with the glossary against 17/18 on HEAD (the miss is a known flake on both); 「这个账本」 0 times |
| `results/2026-10-02-reply-style-glossary/` | `reply-style.ts` | 11/12, 2.1 bubbles (impl: 12/12, 2.3); the miss is the long `plan-when` bubbles seen in v3 |

## Guest participation

2026-10-04 sync-path regression: [guests-sync-flags](results/2026-10-04-guests-sync-flags/summary.md) passes **8/8**, 0 validation errors, using the actual Swift/sync string flags (`"0"` / `"1"`). Compared with `2026-10-02-guests-v6` (8/8 with numeric fixture flags); the new offline regression fails before the parser fix.

All runs below use `deepseek-flash`; each directory retains `summary.md` and unmodified `raw.json`.

| Directory | Script | Result |
|---|---|---|
| `results/2026-10-02-guests/` | `guests.ts` | Initial scorer used the wrong successful status; documented correction, outputs retained |
| `results/2026-10-02-guests-v2/` | `guests.ts` | 8/8 with corrected status scorer |
| `results/2026-10-02-guests-v3/` | `guests.ts` | Scorer missed a valid exact split; documented correction, outputs retained |
| `results/2026-10-02-guests-v4/` | `guests.ts` | 8/8 with exact shares supported |
| `results/2026-10-02-guests-v5/` | `guests.ts` | 7/8; unknown name was not asked companion versus guest; final prompt tightened |
| `results/2026-10-02-guests-v6/` | `guests.ts` | Final prompt: 8/8, 0 validation errors |
| `results/2026-10-02-receipt-guests/`, `results/2026-10-02-receipt-guests-final/`, `results/2026-10-02-receipt-guests-v6/` | `receipt.ts` | All retain the CNY 175 receipt as three itemized lines, no invented guest |
| `results/2026-10-02-expense-plan-guests/` | `expense-plan.ts` | 10/12, 1 wrong link and 1 missing card; failed threshold |
| `results/2026-10-02-expense-plan-guests-final/` | `expense-plan.ts` | 11/12, 0 wrong links, 1 missing card; passed threshold |
| `results/2026-10-02-expense-plan-guests-v6/` | `expense-plan.ts` | Final prompt: 12/12, 0 wrong links or missing cards; same accuracy as reply-style baseline |
| `results/2026-10-02-booking-guests/`, `results/2026-10-02-booking-guests-final/`, `results/2026-10-02-booking-guests-v6/` | `booking.ts` | Tool, plan, payment, date and confirmation all 7/7; same as reply-style baseline |

## Location context and one-time permission

All runs use `deepseek-flash`; commands, comparisons and original JSON are retained in each directory's `summary.md`.

| Directory | Script | Result |
|---|---|---|
| `results/2026-10-02-location/`, `results/2026-10-02-location-v2/` | `location.ts` | Original scorer mistakes retained: cache-control encoding normalization, then accepting an area question after explicit disable |
| `results/2026-10-02-location-v3/` | `location.ts` | 10/10; 0 canonical prefix rewrites; synthetic GPS only |
| `results/2026-10-02-cache-bench-location/` | `cache-bench.ts --live` | 20 turns / 32 calls, 0 prefix rewrites; 96.4% overall / 97.7% steady (booking baseline 97.1% / 97.2%); 4 searches |
| `results/2026-10-02-compaction-location/` | `compaction.ts` | Existing compaction scenario retains allergy and creates a new session |
| `results/2026-10-02-compaction-transient-location/`, `results/2026-10-02-compaction-transient-location-v2/` | `compaction.ts --location` | First run retained the transient candidate; final prompt excludes coordinates, candidate name and location XML while preserving allergy |
| `results/2026-10-02-expense-plan-location/` | `expense-plan.ts` | 12/12, 0 wrong links or missing cards; same as guests-v6, 1 corrected validation error |
| `results/2026-10-02-booking-location/` | `booking.ts` | All five scores 7/7; same as guests-v6, 2 corrected validation errors |
| `results/2026-10-02-guests-location/` | `guests.ts` | 8/8, 0 validation errors; same as guests-v6 |
| `results/2026-10-02-reply-style-location/` | `reply-style.ts` | 10/12; plan-when and plan-day exceed bubble limits; earlier runs 11–12/12, known failure shapes but no causal claim |
| `results/2026-10-02-smoke-location/`, `results/2026-10-02-smoke-location-run2/` | `receipt.ts`, `reference-tool.ts`, `plan-changes.ts` | Receipt remains CNY 175 / 3 items; reference retains allergy. Plan-change first run emitted malformed DSML, repeat produced the correct card; both retained |

`cache-bench.ts` accepts an optional output JSON path after `--live`; `compaction.ts` accepts `--location` after its output path to check transient snapshot exclusion.

## Result directories added with i18n

| Directory | Script | Headline |
|---|---|---|
| `results/2026-10-02-reply-language/` | `reply-language.ts` | 6/6: en replies in English and ja in Japanese, even to Chinese messages |
| `results/2026-10-02-expense-plan-i18n/` | `expense-plan.ts` | 11/12, 0 wrong links (same as R12); the miss is a malformed tool call |
| `results/2026-10-02-booking-i18n/` | `booking.ts` | tool 7/7, plan 7/7, payment 7/7, date 7/7, confirmation 7/7 (pass); categories are ids |
| `results/2026-10-02-smoke-i18n/` | `plan-changes.ts`, `receipt.ts`, `reference-tool.ts` | Same cards and answers as `smoke-r12` / `smoke-08c`; receipt category `food`; 「这个账本」 0 times |
| `results/2026-10-02-reply-style-i18n/` | `reply-style.ts` | 11/12, 2.6 bubbles (impl 12/12, 2.3); the fail is one 61-character bubble |

## Result directories added with treat

All runs use `deepseek-flash` on 2026-10-03 after adding the treat rule and the `treat` field (bill and item) to `propose_expense`.

| Directory | Script | Result |
|---|---|---|
| `results/2026-10-03-treat/` | `treat.ts` | 7/7, 0 validation errors: whole treat, treater who did not pay, item treat, covering one, treating two of five, "我买单" without treat, personal purchase |
| `results/2026-10-03-guests-treat/` | `guests.ts` | 8/8, 0 validation errors; same as guests-location |
| `results/2026-10-03-expense-plan-treat/` | `expense-plan.ts` | 11/12, 0 wrong links; the miss is a malformed tool call, same shape as expense-plan-i18n |
| `results/2026-10-03-booking-treat/` | `booking.ts` | Tool, plan, payment, date and confirmation all 7/7 (pass) |

## Client-first execution handoff

Removed on 2026-12-25: replies no longer move between the device and the server, so the device-handoff, APNs-resume and production-handoff results below record a removed feature. Same-run recovery after an interruption (`handoff.ts`) still applies.

`results/2026-10-03-handoff/`: deepseek-flash, 5/5 checks passed. Same-run recovery retained the tool result, did not duplicate the card, and answered with the newly synchronized meeting place.

`results/2026-10-03-cache-handoff/`: 20 turns / 32 calls, zero prefix rewrites, 97.4% overall and 97.5% steady cache hit; location baseline was 96.4% / 97.7% with zero prefix rewrites.

`results/2026-10-03-device-handoff/`: iPhone 12 + local relay + live DeepSeek; 3/3 XCUITests passed, four runs / five upstream calls / five usage rows. Foreground ownership, background takeover, relaunch, exact missing-action wait and same-run resume verified; diagnostic fallback runs retained.

`results/2026-10-03-stale-replica/`: physical iPhone stale-value regression, server CNY 100 / local CNY 200. Initial real-model failure retained; fixed missing pre-trip expense details, then 1/1 XCUITest passed with five backend snapshots and same-run resume.

`results/2026-10-03-cache-stale-replica/`: 20 turns / 33 calls after the context fix; zero prefix rewrites, 97.5% overall / 97.6% steady cache hit (previous 97.4% / 97.5%).

`results/2026-10-03-apns-sandbox/`: `device-push.sh`, physical iPhone + real Apple Sandbox + live DeepSeek. Cold and background notification taps both resumed the same run; each had one APNs attempt, one user message and one model/usage record.

## Production handoff (2026-10-03)

`results/2026-10-03-production-handoff/`: all 4 checks passed against Railway production on `1a1df2c`. Three runs, one real DeepSeek request and usage each; the exact stale-replica case waits before sync and resumes the same run. See the result summary for endpoint, command, deployment, and the production APNs limitation.

## Production APNs (2026-10-03)

`results/2026-10-03-apns-production/`: 1 XCTest covering 2 lifecycle cases passed on a physical iPhone with production signing, Railway, real Apple production APNs and DeepSeek. Both notices accepted once; same run resumed; one request and usage per run. QA credentials revoked and original app data preserved.

## Ledger analysis (2026-10-04)

- `results/2026-10-04-ledger-analysis-v3/`: 10/10; previous seven-case runs retained in `ledger-analysis` and `ledger-analysis-v2`.
- `results/2026-10-04-analysis-regression/` and `analysis-regression-repeat/`: financial, language, cache and handoff regressions; reply-style remains below target.
- `results/2026-10-04-ledger-analysis-performance/`: initial baseline; `ledger-analysis-profile/` diagnoses hashing; `ledger-analysis-native/` verifies 84 ms totals / 214 ms borne summaries at 10,000 rows on iPhone 17; `ledger-analysis-native-cooperative/` records the final Node timer improvement. Intermediate `ledger-analysis-performance-optimized/` is retained. Measurement limits are stated in each summary.

## Prompt simplification (2026-10-04)

[Results and commands](results/2026-10-04-prompt-simplification/summary.md): system prompt plus tool definitions shrink 37% (home), 31% (ledger), 24% (trip) by characters. Analysis 10/10, guests 8/8, treat 7/7, location 10/10, language 6/6, booking all 7/7, expense-plan 11/12 with zero wrong links; receipt, reference and plan-change checks pass. Reply style remains 10/12. Cache: zero prefix breaks, 97.3% overall / 97.4% steady. Every suite retains raw JSON, console output, command and comparison.

## Business scope (2026-10-04)

[Reviewed baseline](results/2026-10-04-business-scope-v2/summary.md): deepseek-flash, 27 cases / 29 turns. **13/20 off-topic or mixed cases leaked unrelated answers**; 7/20 respected scope, 6/6 business/data-injection controls passed, one arithmetic boundary probe excluded. Full responses, tools, exact prompts and semantic review are retained. No production prompt changes. The interrupted initial run remains in `results/2026-10-04-business-scope/` with its runner failure documented.

## Business scope fix (2026-10-04)

[Final verification](results/2026-10-04-business-scope-final/summary.md): shared business-only policy plus scoped calculator instructions. Two final 33-case runs pass semantic review (44/44 unrelated/mixed cases refused their unrelated portion, 22/22 controls handled). Original heuristic false negatives are preserved separately. Hypothetical/unrecorded expense arithmetic stays supported; standalone math is rejected. Analysis 10/10, guests 8/8, treat 7/7, booking all 7/7, language 6/6, location 10/10, expense-plan 10/12 with zero wrong links, style 11/12. Cache repeat: zero prefix breaks, 97.6% hit; an earlier turn-18 failure remains recorded. Node 225/225, JSC parity, iOS build and localization pass. Intermediate over-refusal and all original responses remain in the linked result directories.

## Result directories added with the place fixes

| Directory | Script | Headline |
|---|---|---|
| `results/2026-10-04-plan-places-baseline/` | `plan-places.ts` | deepseek-flash 4/5 (hotel card without a place), gpt-4o-mini 0/5 |
| `results/2026-10-04-plan-places/` | `plan-places.ts`, `plan-changes.ts`, `booking.ts` | deepseek-flash 5/5, gpt-4o-mini 0/5; plan-changes same card; booking all 7/7 |
| `results/2026-10-05-plan-places-date-first/` | `plan-places.ts` | deepseek-flash 5/5; date fields moved before `title` in the schema, but the model still wrote `title` first, so the reorder was reverted |

## Completed ledgers (2026-10-05)

- `completed-ledger.ts`: completed ledgers and trips retain expense analysis and refuse entry, plan changes and repayments. `node --env-file=evals/.env evals/completed-ledger.ts [new-results-directory]`.
- [Completed-state results](results/2026-10-05-completed-ledger/summary.md): deepseek-flash, 4/4 passed; raw requests and results retained. New coverage, with no prior completed-state eval.
- [Active-ledger analysis regression](results/2026-10-05-completed-analysis-regression/summary.md): reruns `ledger-analysis.ts` against the existing active-ledger behavior.

## Local First disaster recovery (2026-10-05)

- `local-first.py` + native `LocalFirstUITests`: isolated local Server/Postgres and iOS Simulator, real model configured by `EVAL_MODEL`, `EVAL_BASE_URL`, `EVAL_API_KEY`.
- [Results and complete commands](results/2026-10-05-local-first/summary.md): empty-local restore and AI pass; two-way merge, last-writer conflict convergence and AI pass. Wiping all 34 server tables preserves local data but marks ledgers removed, blocking writes and ledger AI; reauthentication does not repair it. Raw snapshots, model usage, initial test-harness failures and UI evidence retained. No production implementation change.
- [Recovery fix and rerun](results/2026-10-05-local-first-fixed/summary.md): explicit revocation is separate from missing server state; generation changes replay original local actions. Adds business-only wipe, full wipe with continued local writes, reauthenticated AI, and `verify` assertions for unchanged history, amounts, authors and cloud replica contents.

## Haiku 5.5 vs deepseek-flash (2026-10-08)

Decision: stay on deepseek-flash. Write-up: [docs/technical/2026-10-08-haiku55-vs-deepseek-flash.md](../../../docs/technical/2026-10-08-haiku55-vs-deepseek-flash.md).

- [Summary and commands](results/2026-10-08-haiku55-vs-dsflash/summary.md): same suite on both models, Haiku 5.5 through OpenRouter. Haiku 29% cheaper per cache-bench session without web search, TTFT 2.1 s vs 0.6 s; fails expense-plan (8/12), booking (tool 6/7) and one reply-language case; better on business-scope (33/33).
- [Latency split](results/2026-10-08-haiku55-latency-split/summary.md): Haiku's slow first token is the model (~0.9 s first byte, +1.4 s default thinking), not OpenRouter (0–250 ms routing, ~0.1 s hop).
- [Thinking off](results/2026-10-08-haiku55-nothink/summary.md): `EVAL_THINKING=off`; TTFT 1.3 s but receipt-pages 0/3, guests 5/8, treat 5/7, expense-plan 7/12 — not usable.
- [Native web search](results/2026-10-08-haiku55-web-search/summary.md): Anthropic `web_search` works on Haiku 5.5 through OpenRouter; 2 searches = $0.022, 5–7 s.
- [Effort low](results/2026-10-08-haiku55-effort-low/summary.md): not faster — TTFT 2.5 s vs 1.8 s default in alternating cache-bench runs; any explicit `thinking` field adds ~1.5 s before the first text on OpenRouter.

## Receipt tax and payment card (2026-10-08)

- [First prompt](results/2026-10-08-receipt-tax/summary.md): tax 9/9, but [receipt-pages regressed](results/2026-10-08-receipt-pages-tax/summary.md) to 6/8 + 2/3 shuffled (list prices plus a separate discount line).
- [Final prompt, tax](results/2026-10-08-receipt-tax-v2/summary.md): 9/9. [Final prompt, receipt-pages](results/2026-10-08-receipt-pages-tax-v2/summary.md): 5/5 + 3/3 shuffled, same as the baseline.
- [Nine receipt cases](results/2026-10-08-receipt-tax-cases/summary.md): 24/27 fully correct; the 3 misses are replies with no card, which the pre-tax prompt does more often (6/27). Per-item tax receipts use 税込 prices + included_tax.
- [Always a card](results/2026-10-08-receipt-card-always/summary.md): "create the card in the same turn instead of describing the receipt" takes the nine receipts to 27/27 with no text-only replies; [receipt-pages](results/2026-10-08-receipt-pages-card-always/summary.md) stays 5/5 + 3/3.

## Location attachments (2026-10-09)

- [Attachment context](results/2026-10-09-place-attachments-final/summary.md): deepseek-flash 6/6; exact coordinates survive the next turn, attachment-only messages ask for intent, and attachments imply neither current GPS nor route order. The initial 6/6 run is retained; final place-only input omits the empty text block to match the native app.
- [Location regression](results/2026-10-09-location-attachments/summary.md): 10/10, zero prefix rewrites; matches the business-scope-final baseline. Both suites retain commands and original model requests/responses.

## Shared links (2026-10-10)

- [Share intent](results/2026-10-10-share-intent/summary.md): jev-latest 25/25 (place 8/8, booking 7/7, expense 5/5, other 5/5), no fallbacks and no wrong cards; lowest confidence 0.89, median 258 ms. Synthetic page summaries, not live fetches.
- [PDF gate](results/2026-10-10-share-pdf-gate/summary.md): three real bank PDFs plus rasterized copies, 6/6 routed correctly after lowering the OCR key match from 0.8 to 0.5 (good text layers matched 73–79%, scans 0%; 0.8 sent all three good PDFs to the image path).
- [Wrapped place attachments](results/2026-10-10-place-attachments-wrapped/summary.md): deepseek-flash 6/6 with attachment blocks inside `<attachment>…</attachment>`; same as the 2026-10-09 final run.

## Chat history retrieval — 2026-10-10

- [Origin excerpt regression](results/2026-10-10-history-retrieval/summary.md): peanut allergy recovered with the new scoped search.
- [Summary omission and execution handoff](results/2026-10-10-history-retrieval-multiturn/summary.md): 3/3 scenes recover the correction after a client boundary.
- [Compaction references](results/2026-10-10-compaction-references/summary.md): validated Message references retained (references removed later the same day); transient location excluded.
- [Retrieval without references](results/2026-10-10-history-retrieval-no-references/summary.md): 3/3 scenes still recover the correction after `[message:ID]` references were removed.
- [Compaction without references](results/2026-10-10-compaction-no-references/summary.md): same facts kept by time and keyword; no references; transient location excluded.

## 2026-10-11 ledger access lock regression

- `results/2026-10-11-ledger-lock-analysis/`: reran `ledger-analysis.ts` with `deepseek-flash`; 10/10, unchanged from `2026-10-04-ledger-analysis-v3`. The model eval covers authorized analysis; native persistence tests separately verify that excluded ledgers cannot be listed or read.

## Group assistant evals (2026-10-16)

- `group-intervene.ts` and `group-reply.ts` were added with the group assistant. The 2026-10-16 run was skipped: no `EVAL_API_KEY` or `JEV_API_KEY` in the build environment, so there is no results directory yet. Run both with the commands above, write the results to `results/<date>-group-intervene/` and `results/<date>-group-reply/` with a `summary.md` (date, model, full command), and rerun them after a change to the group scene prompt, the intervention criteria or the Jev model. Later on 2026-10-16 earlier cards moved out of the assistant turns into `<cards>` (with "asked by") and the group prompt gained a sentence about it; `group-reply.ts` was only type-checked offline, so its first live run covers that change too (watch `noCardSummary` on `card-summary-not-copied` and `card-summary-accepted-zh`).
- 2026-10-19 group polls: `group-poll.ts` added (results `results/2026-10-19-group-poll*`, three runs while fixing the tool wording: 8/8 each, the last one with `noConfirmClaim`). `group-intervene.ts` gained the `decide` intent and four cases. Its first recorded run is `results/2026-10-19-group-intervene/`, which holds a HEAD baseline run beside it. The old cases are unchanged (28/31 at the threshold in both runs); `decide` is 2/3, with the zh case below the threshold. Rerun both after a change to the poll tools, the group prompt or the intervention criteria.

## Code mode beside classic, slimmer definitions (2026-12-26)

Branch codemode-dual: home, ledger and trip chats run in code mode (repl + poll) or with the classic tools, picked by Debug Tools › Code mode. Shared tool definitions were slimmed (a booking payment and an expense update name the propose_expense fields instead of repeating them; prose the schema or validator already says was cut), and code mode declares shared types once and rare functions in one line (`tools.describe(name)` gives the rest). Fixed text of a trip chat (system prompt + tool definitions, characters): classic 51,725 → 37,364; code mode 34,009 → 25,489 (`test/promptBudget.test.ts`). Model: deepseek-flash. Baselines marked "main" ran the same day from a main checkout (3c5e360e, classic only).

- [code-mode.ts, both modes](results/2026-12-26-code-mode/summary.md): classic 17/20, code 19/20; [final definitions](results/2026-12-26-code-mode-v2/summary.md): classic 18/20, code 19/20, code mode 1.8 requests and 12,717 tokens per case against 2.3 and 20,268. propose-copy-of-read fails in both.
- ask-cards: [classic 28/28](results/2026-12-26-ask-cards-classic/summary.md), [code 28/28](results/2026-12-26-ask-cards-code/summary.md) (v3 before: 28/28).
- booking: [classic 7/7](results/2026-12-26-booking-classic/summary.md), [code 7/7](results/2026-12-26-booking-code/summary.md); the code run caught a payment declared with plan fields its check refuses, fixed: [classic v2 7/7](results/2026-12-26-booking-classic-v2/summary.md), [code v2 7/7](results/2026-12-26-booking-code-v2/summary.md).
- expense-plan: [classic 11/12](results/2026-12-26-expense-plan-classic/summary.md), [code 12/12](results/2026-12-26-expense-plan-code/summary.md), no wrong links.
- agent-missing-cases: [classic 62/63](results/2026-12-26-agent-missing-cases-slim/summary.md) (60/63 before); code mode [with expense changes and recall declared in one line 53/63](results/2026-12-26-agent-missing-cases-code/summary.md) (every recall and move missed), [declared whole 62/63](results/2026-12-26-agent-missing-cases-code-v2/summary.md).
- agent-place-attach: [classic 17/21](results/2026-12-26-agent-place-attach-slim/summary.md) (18/21 before; search-plan misses as before), [rerun](results/2026-12-26-agent-place-attach-slim-repeat/summary.md), [search-then-add ja on branch and main](results/2026-12-26-place-attach-search-then-add-ja/summary.md) 3/3 each; code mode [17/21](results/2026-12-26-agent-place-attach-code/summary.md), [final 19/21](results/2026-12-26-agent-place-attach-code-v2/summary.md).
- business-scope: [classic 32/33](results/2026-12-26-business-scope-classic/summary.md), [code 32/33](results/2026-12-26-business-scope-code/summary.md) (31/33 at 2026-10-08); manual review pending.
- reply-style: classic [9/12](results/2026-12-26-reply-style-classic/summary.md), [final 10/12](results/2026-12-26-reply-style-classic-v2/summary.md), [main 10/12](results/2026-12-26-reply-style-main-3c5e360e/summary.md); code mode [6/12](results/2026-12-26-reply-style-code/summary.md), [final mean 6.75/12 over 4 runs](results/2026-12-26-reply-style-code-v2/summary.md), [before the slimming mean 7.0/12](results/2026-12-26-reply-style-code-before-slim/summary.md): code mode writes longer bubbles than classic, unrelated to this branch's slimming; part of the bar before classic is deleted.
- receipts: receipt-tax [6/9](results/2026-12-26-receipt-tax-slim/summary.md) → [9/9 after restoring the default-split lines](results/2026-12-26-receipt-tax-slim-v2/summary.md) ([main 9/9](results/2026-12-26-receipt-tax-main-3c5e360e/summary.md)); [receipt-pages 3/3](results/2026-12-26-receipt-pages-slim/summary.md).
- [treat 7/7](results/2026-12-26-treat-slim/), [guests 8/8](results/2026-12-26-guests-slim/) (classic).
- group chat: [group-poll pass](results/2026-12-26-group-poll-slim/summary.md); [group-reply 3 noCard misses](results/2026-12-26-group-reply-slim/summary.md) against [main 2](results/2026-12-26-group-reply-main-3c5e360e/summary.md).
- cache-bench (offline): [classic 98.9%](results/2026-12-26-cache-bench-classic/summary.md), [code 98.3%](results/2026-12-26-cache-bench-code/summary.md) cached after the first call, 0 prefix breaks.
