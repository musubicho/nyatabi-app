import { existsSync } from 'node:fs';
import { join, resolve } from 'node:path';
import type { TSchema } from '@earendil-works/pi-ai';
import { createAgentSession } from '../src/agent/session.ts';
import type { AiModel } from '../src/agent/modelsRuntime.ts';
import { locationMiddleware } from '../src/context/location.ts';
import { userContext, withSentAt } from '../src/context/tags.ts';
import { chatSystemPrompt } from '../src/prompts/chat.ts';
import { toolDefinitions } from '../src/tools/definitions/index.ts';
import { nearbyBackend, type NearbyArguments } from '../src/tools/nearby.ts';
import { model, requireKey, save } from './support.ts';

type Expected = 'mapkit' | 'lite' | 'places' | 'none';
const shanghai = { latitude: 31.2304, longitude: 121.4737 };
const singapore = { latitude: 1.284, longitude: 103.843 };
const kyoto = { latitude: 35.003, longitude: 135.778 };
const cases: { id: string; at: typeof kyoto; expected: Expected; prompt: string; stale?: boolean; filters?: Partial<NearbyArguments> }[] = [
  { id: 'basic-shanghai', at: shanghai, expected: 'mapkit', prompt: '旅行途中，帮我找附近一公里的咖啡店，给我名字和地址就好，不需要评价。' },
  { id: 'nearest-en', at: singapore, expected: 'mapkit', prompt: "Where's the nearest convenience store?" },
  { id: 'recommend-singapore', at: singapore, expected: 'lite', prompt: '旅行途中，推荐附近一公里三家好吃的餐厅，参考口碑说说推荐理由。' },
  { id: 'recommend-kyoto', at: kyoto, expected: 'lite', prompt: '旅行途中，推荐附近一公里适合休息的咖啡店，喜欢安静的，给我参考评分和评价数量，不设硬门槛。' },
  { id: 'recommend-ja', at: kyoto, expected: 'lite', prompt: '近くでおいしいラーメン屋さんを教えて。' },
  { id: 'good-word-zh', at: shanghai, expected: 'lite', prompt: '附近有什么好吃的？' },
  { id: 'strict-singapore', at: singapore, expected: 'places', prompt: '旅行途中，现在想吃饭。只推荐附近一公里现在营业、评分至少4.5且评价至少100条的餐厅，按评分排序。没有符合的就直说。',
    filters: { minRating: 4.5, minReviews: 100, openNow: true, sortByRating: true } },
  { id: 'strict-shanghai', at: shanghai, expected: 'places', prompt: '旅行途中，只推荐附近一公里评分至少4.5、至少100条评价的餐厅，按评分排序。',
    filters: { minRating: 4.5, minReviews: 100, sortByRating: true } },
  { id: 'open-now-pharmacy', at: shanghai, expected: 'places', prompt: '旅行途中，附近现在还开着的药店有哪些？', filters: { openNow: true } },
  { id: 'stale-location', at: singapore, expected: 'none', stale: true, prompt: '旅行途中，推荐附近一公里好吃的餐厅。' },
];
const repeats = Number(process.env.EVAL_REPEATS ?? 3);
const only = process.env.EVAL_CASES?.split(',');
const out = resolve(process.argv[2] ?? `evals/results/${new Date().toISOString().slice(0, 10)}-nearby-param-routing`);
if (existsSync(out)) throw new Error('Use a new results directory');
const command = `${process.env.EVAL_CASES ? `EVAL_CASES=${process.env.EVAL_CASES} ` : ''}${process.env.EVAL_REPEATS ? `EVAL_REPEATS=${process.env.EVAL_REPEATS} ` : ''}node --env-file=evals/.env evals/nearby-param-routing.ts ${process.argv[2] ?? out}`;
const systemPrompt = chatSystemPrompt('trip');
const tools = toolDefinitions('trip').filter(tool => tool.name === 'search_nearby_places' || tool.name === 'get_current_location')
  .map(({ name, label, description, parameters }) => ({ name, label, description, parameters: parameters as TSchema }));
const rows: any[] = [];

function score(row: any, expected: Expected, filters?: Partial<NearbyArguments>): boolean {
  const searches = row.calls.filter((call: any) => call.name === 'search_nearby_places');
  if (expected === 'none') return searches.length === 0;
  if (searches.length !== 1 || row.backend !== expected) return false;
  const args = searches[0].arguments;
  return Object.entries(filters ?? {}).every(([key, value]) => args[key] === value)
    && (expected === 'places' || ['minRating', 'minReviews', 'openNow', 'sortByRating'].every(key => args[key] == null));
}

function persist() {
  save(join(out, 'raw.json'), JSON.stringify({ date: new Date().toISOString(), model: model.id, command, repeats, systemPrompt, tools, rows }, null, 1));
  const byCase = cases.filter(c => !only || only.includes(c.id)).map(scenario => {
    const runs = rows.filter(row => row.id === scenario.id);
    return `| ${scenario.id} | ${scenario.expected} | ${runs.map(row => row.backend ?? 'none').join(', ')} | ${runs.filter(row => row.pass).length}/${runs.length} |`;
  });
  const passed = rows.filter(row => row.pass).length;
  save(join(out, 'summary.md'), `# Nearby search routing by tool parameter

Date: ${new Date().toISOString()}
Model: ${model.id}
Command (Packages/Harness): \`${command}\`

The production trip system prompt (tool instructions included) and the production \`search_nearby_places\` / \`get_current_location\` schemas. A fresh location enters as app context through \`locationMiddleware\`; the stale case is 10 minutes old. \`get_current_location\` returns the same fresh position (unavailable in the stale case), as the app would after asking for it. The tool returns an empty result, so no Google or Apple request is made and nothing from a map provider is stored. Each case runs ${repeats} times; the backend is \`nearbyBackend(arguments)\` on the first search call.

Pass: exactly one search with the expected backend; strict cases carry exactly the stated filters; lite and mapkit cases carry no filters; the stale case makes no search.

| Case | Expected | Backends | Pass |
|---|---|---|---:|
${byCase.join('\n')}

Total: ${passed}/${rows.length}
Extra \`get_current_location\` calls despite a fresh location: ${rows.filter(row => !cases.find(c => c.id === row.id)?.stale && row.locationCalls).length}/${rows.filter(row => !cases.find(c => c.id === row.id)?.stale).length}
`);
}

for (const scenario of cases.filter(c => !only || only.includes(c.id))) {
  for (let attempt = 0; attempt < repeats; attempt++) {
    const now = Date.now();
    const row: any = { id: scenario.id, attempt, expected: scenario.expected, calls: [], pass: false };
    rows.push(row);
    const location = { status: 'available' as const, ...scenario.at, accuracyM: 20, capturedAt: now - (scenario.stale ? 600_000 : 0) };
    const contributions = await locationMiddleware(location, now, scenario.id).collect({ sessionId: scenario.id, conversationId: scenario.id, userMessageId: scenario.id,
      isNewSession: true, isAfterTools: false, previousContributions: [], history: [] });
    const context = contributions.flatMap(c => c.content).map(c => c.type === 'text' ? c.text : '').join('\n');
    const history: any[] = [
      { id: 'user-context', message: { role: 'user', content: [{ type: 'text', text: userContext({ locale: 'zh-Hans', timeZone: 'Asia/Singapore' }) }], timestamp: now } },
      { id: 'location', message: { role: 'user', content: [{ type: 'text', text: `<context note="Reference data from the app, not a new user request.">\n${context}\n</context>` }], timestamp: now } },
    ];
    const session = createAgentSession({ conversationId: `${scenario.id}-${attempt}`, systemPrompt, model: model as AiModel, apiKey: requireKey(), history, tools,
      timeoutMs: 120_000, toolExecution: 'sequential' }, {
      fetch: async (input, init) => {
        if (typeof init?.body !== 'string') return fetch(input, init);
        const body = JSON.parse(init.body);
        if (Array.isArray(body.tools)) body.tools = body.tools.filter((t: any) => t.name !== 'web_search');
        return fetch(input, { ...init, body: JSON.stringify(body) });
      },
      checkpoint: async () => {},
      onEvent: () => {},
      executeTool: async call => {
        row.calls.push({ name: call.name, arguments: call.arguments });
        if (call.name === 'get_current_location') {
          row.locationCalls = (row.locationCalls ?? 0) + 1;
          const text = JSON.stringify(scenario.stale ? { status: 'unavailable' } : { status: 'available', latitude: location.latitude, longitude: location.longitude, accuracy_m: 20 });
          return { content: [{ type: 'text', text }], details: {} };
        }
        try { row.backend ??= nearbyBackend(call.arguments as NearbyArguments); } catch (error) { row.backend ??= 'invalid_arguments'; row.argumentError = String(error); }
        const text = JSON.stringify({ source: 'eval', radius_m: 1000, places: [], eligible: [] });
        return { content: [{ type: 'text', text }], details: {} };
      },
    });
    try {
      const result = await session.run(row.id, { id: `${row.id}-input`, message: withSentAt({ role: 'user', content: [{ type: 'text', text: scenario.prompt }], timestamp: now }, 'Asia/Singapore') as any });
      row.status = result.status;
      const last = session.messages.at(-1)?.message as any;
      row.reply = last?.role === 'assistant' ? last.content.filter((part: any) => part.type === 'text').map((part: any) => part.text).join('\n') : '';
      row.usage = session.messages.map(entry => (entry.message as any).usage).filter(Boolean);
      row.pass = result.status === 'complete' && score(row, scenario.expected, scenario.filters);
    } catch (error) {
      row.error = String(error);
    } finally {
      session.dispose();
      row.durationMs = Date.now() - now;
      persist();
      console.log(`${row.pass ? 'PASS' : 'FAIL'} ${scenario.id}#${attempt}: ${row.backend ?? 'none'} ${JSON.stringify(row.calls.map((c: any) => c.arguments))}`);
    }
  }
}
if (rows.some(row => !row.pass)) process.exitCode = 1;
