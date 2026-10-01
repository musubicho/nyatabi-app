# Evals

| Script | What it measures | Run |
|---|---|---|
| `jev-memory.ts` | Jev (TypeSafe System One) accuracy on Chinese memory extraction: 22-trait catalog, then source/lifetime per hit, over 36 samples | `JEV_API_KEY=… [JEV_MODEL=jev-latest] node evals/jev-memory.ts` → `results/2026-10-01-jev-memory/<model>/` |
| `jev-subjects.ts` | Jev subject detection for shared-ledger memory: which of self / ledger participants a message is about, then per-subject diet and health traits, over 14 samples | `JEV_API_KEY=… [JEV_MODEL=jev-latest] node evals/jev-subjects.ts` → `results/2026-10-01-jev-subjects/<model>/` |
| `memory-v2.ts` | Memory v2 live: Jev routing (which on-demand features a message touches, who it states or retracts facts about) over 14 messages, then the whole background write — Jev classify plus the LLM operator — over 5 add / update / reinforce / delete cases | `JEV_API_KEY=… DEEPSEEK_API_KEY=… node evals/memory-v2.ts` → `results/2026-10-01-memory-v2/` |
| `../../../Server/test/memory-chain.live.spec.ts` | Memory v2 end to end on the real server stack (runner, Postgres, billing) with DeepSeek and Jev: the 7-turn 京都 scenario, the messages each turn sends, memories written, usage | `LIVE_AGENT_API_KEY=… LIVE_JEV_API_KEY=… pnpm --dir Server exec vitest run test/memory-chain.live.spec.ts` → `results/2026-10-01-memory-chain/raw.json` |
| `cache-bench.ts` | 20-turn trip conversation: new characters per request, prefix rewrites, and with `--live` the real DeepSeek cache hit | `node evals/cache-bench.ts [--live]` → `results/<date>-cache-bench-*/` |
| `delta-accuracy.ts` | Whether list sections sent as changes (`<added>`/`<removed>`) stay accurate over 60 turns, against full resends and periodic full copies | `node evals/delta-accuracy.ts <arm> <seed> <out.json>` → `results/<date>-delta-accuracy-60*/`; arms: `delta` (current code), `changes-only`, `full`, `cp` (`CP_N`, `CP_KB`) |
| `compaction.ts` | Append-only compaction on a live model: prefix reuse, cache hits, summary quality, recall after compaction | `node evals/compaction.ts <out.json>` → `results/<date>-compaction/` |
| `thinking-cache.ts` | Whether switching DeepSeek thinking on/off between two requests breaks the prefix cache | `node evals/thinking-cache.ts <out.json>` → `results/<date>-thinking-cache/` |
| `reference-tool.ts` | The model reads back the home chat with `read_reference_conversation` when the excerpt lacks a fact | `node evals/reference-tool.ts [out.json]` → `results/<date>-smoke/` |
| `plan-changes.ts` | One message that moves one plan and cancels another becomes one `propose_plan_changes` card; also counts 「这个账本」 in the reply (a trip, so expected 0) | `node evals/plan-changes.ts [out.json]` → `results/<date>-smoke/` |
| `expense-plan.ts` | Trip expense cards link the right plan: 12 sentences on a 5-day Okinawa trip with 12 plans (an idea, a canceled plan, two 午饭) — time inside a plan, merchant at the plan's place, minibar to lodging, prepaid tour, same title needing `plan_date`, convenience stores, idea and canceled. Pass: ≥ 10/12 correct, 0 wrong links | `node evals/expense-plan.ts [out.json]` → `results/<date>-expense-plan/` |
| `receipt.ts` | A receipt photo (`fixtures/receipt.jpg`) becomes an itemized `propose_expense` card | `node evals/receipt.ts [out.json]` → `results/<date>-smoke/` |
| `capture-requests.ts` | Offline: the exact request bodies for every scenario in the message-assembly doc (no model call) | `node evals/capture-requests.ts <out.json>` |

## Model and rerunning

Live evals read the model from the environment (`support.ts`): `EVAL_API_KEY` (or `DEEPSEEK_API_KEY`), `EVAL_MODEL` (default `deepseek-flash`), `EVAL_BASE_URL` (default `https://api.deepseek.com/anthropic`), `EVAL_API`, `EVAL_PROVIDER`, `EVAL_CONTEXT_WINDOW`. After a model, prompt or context change, rerun the evals it touches into a new `results/<date>-<name>/` directory and compare with the previous one. Each results directory has a `summary.md` with the date, model, command and table, next to the raw JSON.

## Result directories added with 06 / 08c

| Directory | Script | Headline |
|---|---|---|
| `results/2026-10-01-expense-plan/` | `expense-plan.ts` | 12/12 linked correctly, 0 wrong links, 0 validation errors (pass line ≥ 10/12, 0 wrong) |
| `results/2026-10-01-cache-bench-08c/` | `cache-bench.ts --live` | 96.9% overall, 97.0% steady, 0 prefix breaks (run2: 96.2% / 97.0% / 0) |
| `results/2026-10-01-smoke-08c/` | `plan-changes.ts`, `receipt.ts`, `reference-tool.ts` | Same cards and answers as `2026-10-01-smoke`; 「这个账本」 0 times in the plan-changes reply |
