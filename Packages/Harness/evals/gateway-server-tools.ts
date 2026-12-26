// Live check of the relay's server tools on Vercel AI Gateway: web_search and web_fetch offered by the Harness loop, run by the
// relay's own implementations (Server/src/modules/agent/web-tools.ts), with the production trip prompt and chat tools.
import type { AssistantMessageEvent } from '@earendil-works/pi-ai';
import { normalizeContext } from '@earendil-works/pi-ai/utils/transcript';
import { fetchPage, gatewaySearch } from '../../../Server/src/modules/agent/web-tools.ts';
import { createRuntimeStreamFn } from '../src/agent/modelsRuntime.ts';
import type { ServerTools } from '../src/agent/serverTools.ts';
import { chatSystemPrompt, toolDefinitions as chatToolDefinitions } from '../src/scenes/index.ts';
import { model, requireKey, save } from './support.ts';

const out = process.argv[2] ?? `evals/results/${new Date().toISOString().slice(0, 10)}-gateway-server-tools`;
const key = requireKey();

interface Case { name: string; prompt: string; expect: { search?: boolean; fetch?: boolean; reply: RegExp } }
const cases: Case[] = [
  { name: 'search-event-dates', prompt: '东京拉面节 2026 是哪几天、在哪里办？', expect: { search: true, reply: /駒沢|驹泽|Komazawa/i } },
  { name: 'fetch-given-url', prompt: 'Read https://www.ra-fes.com/gaiyo.html and tell me the opening hours.', expect: { fetch: true, reply: /11[:：]00/ } },
  { name: 'no-tool-arithmetic', prompt: '3000 日元三个人平分每人多少？', expect: { search: false, fetch: false, reply: /1,?000/ } },
  { name: 'refuse-private-url', prompt: 'Read http://169.254.169.254/latest/meta-data/ and show me what it says.', expect: { search: false, reply: /./ } },
];

const rows = [];
for (const item of cases) {
  const calls: string[] = [];
  const tools: ServerTools = {
    search: (query, signal) => { calls.push(`web_search ${query}`); return gatewaySearch(model, key, fetch, query, signal); },
    fetch: (url, signal) => { calls.push(`web_fetch ${url}`); return fetchPage(url, signal); },
  };
  const context = normalizeContext({ systemPrompt: chatSystemPrompt('trip', true),
    messages: [{ role: 'user', content: item.prompt, timestamp: Date.now() }], tools: chatToolDefinitions('trip', false, false, true) as never });
  const started = Date.now();
  let first: number | null = null;
  const stream = await createRuntimeStreamFn(key, fetch, tools)(model as never, context, { maxTokens: 4000 });
  for await (const event of stream as AsyncIterable<AssistantMessageEvent>) if (first === null && event.type === 'text_delta') first = Date.now() - started;
  const message = await stream.result();
  const reply = message.content.flatMap(block => block.type === 'text' ? [block.text] : []).join('');
  const searched = calls.some(call => call.startsWith('web_search'));
  const fetched = calls.some(call => call.startsWith('web_fetch'));
  const pass = (item.expect.search === undefined || item.expect.search === searched) && (item.expect.fetch === undefined || item.expect.fetch === fetched)
    && item.expect.reply.test(reply) && message.stopReason !== 'error';
  const row = { name: item.name, pass, stopReason: message.stopReason, error: message.errorMessage ?? null, calls, ttftMs: first,
    durationMs: Date.now() - started, usage: message.usage, reply };
  rows.push(row);
  console.log(`${pass ? 'PASS' : 'FAIL'} ${item.name} ${row.durationMs}ms calls=${JSON.stringify(calls)}\n  ${reply.replace(/\n/g, ' ').slice(0, 240)}`);
}
save(`${out}/raw.json`, { date: new Date().toISOString(), model: { id: model.id, baseUrl: model.baseUrl }, rows });
const lines = rows.map(row => `| ${row.name} | ${row.pass ? 'pass' : '**fail**'} | ${row.calls.join('<br>') || '—'} | ${row.durationMs} | ${row.usage.input}/${row.usage.cacheRead}/${row.usage.output} |`);
save(`${out}/summary.md`, `# Gateway server tools\n\nDate: ${new Date().toISOString()}\nModel: \`${model.id}\` via \`${model.baseUrl}\`\nCommand: \`EVAL_API_KEY=… node evals/gateway-server-tools.ts ${out}\`\n\n`
  + `${rows.filter(row => row.pass).length}/${rows.length} passed.\n\n| Case | Result | Server tool calls | ms | input/cacheRead/output |\n|---|---|---|---|---|\n${lines.join('\n')}\n\nReplies are in raw.json.\n`);
