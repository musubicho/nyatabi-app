import { route } from '../src/memory/jev.ts';
import type { Memory, MemoryOp } from '../src/ports.ts';
import { processMemoryJobs } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey, save } from './support.ts';

const JEV = { apiKey: process.env.JEV_API_KEY ?? '', model: process.env.JEV_MODEL ?? 'jev-latest', baseUrl: 'https://api.typesafe.ai' };
if (!JEV.apiKey) throw new Error('Set JEV_API_KEY to run the memory v2 eval');
const apiKey = requireKey();
const participants = [{ id: 'P2', name: 'Alice' }, { id: 'P3', name: 'Bob' }];
const now = Date.parse('2026-11-04T17:30:00+09:00');
let tokens = 0;
const call = { fetch, config: JEV, onTokens: (n: number) => { tokens += n; } };

type RouteCase = { text: string; assistant?: string; touched?: string[]; facts?: (string | null)[]; retracts?: (string | null)[] };
const ROUTES: RouteCase[] = [
  { text: '帮我订个京都的酒店', touched: ['travel.lodging'] },
  { text: '明天怎么去岚山比较方便', touched: ['travel.transport'] },
  { text: '晚饭吃什么好', touched: ['diet.taste'] },
  { text: '后天的行程帮我排一下', touched: ['travel.pace', 'style.planning'] },
  { text: '这附近有什么好玩的', touched: ['travel.interests'] },
  { text: '这次预算大概多少合适', touched: ['travel.budget'] },
  { text: '记一笔 38 块咖啡' },
  { text: '你好' },
  { text: '我不吃香菜', facts: [null] },
  { text: '其实我现在吃香菜了', retracts: [null] },
  { text: '忘掉 Alice 吃素那条吧，她现在吃肉了', facts: ['P2'], retracts: ['P2'] },
  { text: 'Bob 说他晕车', facts: ['P3'] },
  { text: '我和 Bob 都不吃辣', touched: ['diet.taste'], facts: [null, 'P3'] },
  { text: '就第一家吧，安静点的好', assistant: '三家酒店：A 青旅 ¥120 靠近夜市；B 町屋民宿 ¥680 很安静；C 连锁 ¥380', touched: ['travel.lodging'], facts: [null] },
];

const routeLines: string[] = [];
const routeTally = { touchedTp: 0, touchedFp: 0, touchedFn: 0, subjectOk: 0, subjectTotal: 0 };
const latencies: number[] = [];
for (const c of ROUTES) {
  const started = performance.now();
  const r = await route(call, { text: c.text, assistantText: c.assistant ?? '', participants }, AbortSignal.timeout(5000));
  latencies.push(performance.now() - started);
  const want = new Set(c.touched ?? []);
  const got = new Set(r.touched);
  const tp = [...got].filter(f => want.has(f)).length;
  routeTally.touchedTp += tp;
  routeTally.touchedFp += got.size - tp;
  routeTally.touchedFn += want.size - tp;
  const facts = r.subjects.filter(s => s.fact).map(s => s.participantId);
  const retracts = r.subjects.filter(s => s.retract).map(s => s.participantId);
  const same = (a: (string | null)[], b: (string | null)[]) => JSON.stringify([...a].sort()) === JSON.stringify([...b].sort());
  const ok = same(facts, c.facts ?? []) && same(retracts, c.retracts ?? []);
  routeTally.subjectTotal++;
  if (ok) routeTally.subjectOk++;
  const show = (ids: (string | null)[]) => ids.map(id => id ?? 'self').join(',');
  routeLines.push(`${ok && tp === want.size ? '✓' : '✗'} 「${c.text}」 touched=[${r.touched}] want⊇[${[...want]}] facts=[${show(facts)}] retracts=[${show(retracts)}]`);
}

const memory = (over: Partial<Memory>): Memory => ({
  id: 'm', version: 1, subjectParticipantId: null, ledgerId: null, feature: 'diet.avoid', lifetime: 'long', source: 'stated', observations: 1,
  expiresAt: null, text: '', deleted: false, sourceSessionId: 'S0', ...over,
});
type WriteCase = { text: string; assistant?: string; existing: Memory[]; expect: (ops: MemoryOp[]) => boolean; want: string };
const WRITES: WriteCase[] = [
  { text: '我不吃牛肉，Alice 也是。还有别排太早的行程', existing: [], want: 'add self diet.avoid long, self travel.pace trip, Alice diet.avoid',
    expect: ops => ops.length === 3 && ops.some(o => o.op === 'add' && o.subjectParticipantId === null && o.feature.startsWith('diet.') && o.ledgerId === null)
      && ops.some(o => o.op === 'add' && o.feature === 'travel.pace' && o.lifetime === 'trip' && o.ledgerId === 'L1')
      && ops.some(o => o.op === 'add' && o.subjectParticipantId === 'P2' && o.feature.startsWith('diet.')) },
  { text: '其实我现在吃香菜了', existing: [memory({ id: 'm7', text: '不吃香菜' }), memory({ id: 'm8', text: '不吃牛肉' })], want: 'delete m7 only',
    expect: ops => ops.length === 1 && ops[0].op === 'delete' && ops[0].id === 'm7' },
  { text: '我对花生过敏，膝盖这个月也不太好', existing: [], want: 'add diet.allergy long, add profile.health recent (expires)',
    expect: ops => ops.some(o => o.op === 'add' && o.feature === 'diet.allergy' && o.lifetime === 'long')
      && ops.some(o => o.op === 'add' && o.feature === 'profile.health' && o.lifetime === 'recent' && o.expiresAt !== null) },
  { text: '以后都别给我订青旅了，我还是想住安静点的', existing: [memory({ id: 'm10', feature: 'travel.lodging', source: 'inferred', text: '喜欢便宜的青旅' })],
    want: 'update or delete m10, no duplicate add', expect: ops => ops.some(o => (o.op === 'update' || o.op === 'delete') && o.id === 'm10') },
  { text: '回复简短点，跟你说过的', existing: [memory({ id: 'm11', feature: 'style.reply', text: '回复简短' })], want: 'reinforce m11',
    expect: ops => ops.length === 1 && ops[0].op === 'reinforce' && ops[0].id === 'm11' },
];

const writeLines: string[] = [];
let writeOk = 0;
const raw: object[] = [];
for (const c of WRITES) {
  const store = new MemoryStore('C1');
  store.ledgerId = 'L1';
  store.memoryRows.push(...c.existing);
  const r = await route(call, { text: c.text, assistantText: c.assistant ?? '', participants }, AbortSignal.timeout(5000));
  store.jobs.push({ runId: 'J', ledgerId: 'L1', text: c.text, assistantText: c.assistant ?? '', sentAt: now, participants, subjects: r.subjects });
  const operator: string[] = [];
  const host = {
    store, fetch, emit: () => {},
    reader: {} as never,
    usage: (u: { kind: string }) => { if (u.kind === 'memory') operator.push('call'); },
  };
  await processMemoryJobs(host, { model, apiKey, env: { now, locale: 'zh-CN', timeZone: 'Asia/Tokyo', actorId: 'A1' }, jev: JEV });
  const ops = store.completed[0]?.ops ?? [];
  const ok = !store.failed.length && c.expect(ops);
  if (ok) writeOk++;
  raw.push({ text: c.text, subjects: r.subjects, ops, failed: store.failed });
  writeLines.push(`${ok ? '✓' : '✗'} 「${c.text}」 want: ${c.want}\n    ${store.failed.length ? `failed: ${store.failed[0].error}` : JSON.stringify(ops)}`);
}

latencies.sort((a, b) => a - b);
const summary = `date=${new Date().toISOString()}
command: JEV_API_KEY=… DEEPSEEK_API_KEY=… node evals/memory-v2.ts
jev=${JEV.model} operator=${model.id}

## Jev routing (call 1)
${routeLines.join('\n')}
${JSON.stringify(routeTally)}
latency p50 ${latencies[latencies.length >> 1].toFixed(0)}ms max ${latencies.at(-1)!.toFixed(0)}ms

## Background write (Jev calls 2-3 + LLM operator)
${writeLines.join('\n')}
${writeOk}/${WRITES.length} as expected; jev input tokens total ${tokens}
`;
console.log(summary);
save('evals/results/2026-10-01-memory-v2/summary.md', summary);
save('evals/results/2026-10-01-memory-v2/raw.json', raw);
