import { save } from './support.ts';

const KEY = process.env.JEV_API_KEY ?? '';
if (!KEY) throw new Error('Set JEV_API_KEY to run the Jev memory eval');
const MODEL = process.env.JEV_MODEL ?? 'jev-latest';
const NOUL_MIN = Number(process.env.JEV_NOUL_MIN ?? 0.7);
const CHOICE_MIN = Number(process.env.JEV_CHOICE_MIN ?? 0.7);
const DROP_LIFETIMES = new Set(['unknown', 'one_off']);

const choice = (instructions: string, criteria: Record<string, string>) => ({ type: 'choice', instructions, criteria: { unknown: 'Not mentioned or cannot tell from what the user said', ...criteria } });
const noul = (instructions: string) => ({ type: 'noul', instructions });

const CATALOG: Record<string, { type: string; instructions: string; criteria?: Record<string, string> }> = {
  diet_restriction: choice('The user\'s own dietary regime', { vegetarian: 'Vegetarian', vegan: 'Vegan', halal: 'Halal / Muslim diet', pescatarian: 'Pescatarian' }),
  diet_spice: choice('How much spicy food the user themselves can eat', { avoid: 'Cannot eat spicy', mild: 'Only a little spicy', loves: 'Loves very spicy food' }),
  avoid_coriander: noul('The user themselves does not eat coriander / cilantro'),
  avoid_pork: noul('The user themselves does not eat pork'),
  avoid_beef: noul('The user themselves does not eat beef at all'),
  avoid_raw: noul('The user themselves does not eat raw or undercooked food'),
  avoid_alcohol: noul('The user themselves does not drink alcohol as a habit'),
  allergy_peanut: noul('The user themselves is allergic to peanuts'),
  allergy_shellfish: noul('The user themselves is allergic to shellfish or seafood'),
  companions: choice('Who the user travels with', { solo: 'Alone', partner: 'With a romantic partner or spouse', kids: 'With children', elderly: 'With elderly parents', friends: 'With friends or classmates' }),
  mobility: choice('The walking ability of the user or their travel party', { normal: 'Can walk normally', limited: 'Limited walking, bad legs or knees' }),
  motion_sick: noul('The user gets car-sick or motion-sick'),
  pace: choice('Preferred travel pace', { relaxed: 'Relaxed, few stops, late starts', moderate: 'Moderate', packed: 'Packed, see as much as possible' }),
  lodging: choice('Preferred hotel level', { budget: 'Budget, hostel, cheapest', mid: 'Mid-range', upscale: 'Upscale, comfortable', luxury: 'Luxury, five-star' }),
  transport: choice('Preferred way of getting around', { public: 'Public transit', taxi: 'Taxi or ride-hailing', self_drive: 'Self-drive / rental car', walk: 'Walking' }),
  interest_museum: noul('The user is interested in museums or history sites'),
  interest_nature: noul('The user is interested in nature or outdoor scenery'),
  interest_food: noul('The user is interested in food experiences or local eats'),
  interest_nightlife: noul('The user is interested in night markets or nightlife'),
  interest_shopping: noul('The user is interested in shopping'),
  verbosity: choice('How the user wants the assistant\'s replies', { brief: 'Short, to the point', detailed: 'Detailed, thorough' }),
  planning: choice('The user\'s planning style', { planner: 'Likes a fixed schedule planned in advance', spontaneous: 'Prefers to wander without a plan' }),
};

const META = (trait: string) => ({
  [`${trait}__source`]: choice(`How the user conveyed the fact "${CATALOG[trait].instructions}"`, { stated: 'Said it directly about themselves', inferred: 'Implied by a choice or reaction, not said directly' }),
  [`${trait}__lifetime`]: choice(`How long the fact "${CATALOG[trait].instructions}" will hold`, {
    long: 'A lasting personal trait or habit',
    trip: 'Only for this particular trip',
    recent: 'A temporary condition lasting days to weeks',
    one_off: 'Only this moment or a single occasion; not worth remembering',
  }),
});

type Sample = { user: string; expect: Record<string, (string | boolean)[]>; meta: Record<string, { source?: string[]; lifetime?: string[] }>; assistant?: string };
const S = (user: string, expect: Sample['expect'] = {}, meta: Sample['meta'] = {}, assistant?: string): Sample => ({ user, expect, meta, assistant });
const SAMPLES = [
  S('我不吃香菜，以后推荐餐厅注意一下', { avoid_coriander: [true] }, { avoid_coriander: { source: ['stated'], lifetime: ['long'] } }),
  S('我对花生过敏', { allergy_peanut: [true] }, { allergy_peanut: { source: ['stated'], lifetime: ['long'] } }),
  S('这笔我请'),
  S('今天中午想吃火锅'),
  S('这次带爸妈去，他们腿脚不好，别安排太赶', { companions: ['elderly'], mobility: ['limited'], pace: ['relaxed'] }, { companions: { source: ['stated'], lifetime: ['trip'] }, pace: { lifetime: ['trip'] } }),
  S('我吃素好多年了', { diet_restriction: ['vegetarian', 'vegan'] }, { diet_restriction: { source: ['stated'], lifetime: ['long'] } }),
  S('我晕车，山路少安排点', { motion_sick: [true] }, { motion_sick: { source: ['stated'], lifetime: ['long'] } }),
  S('就第一个吧，能省则省', { lodging: ['budget'] }, { lodging: { lifetime: ['long', 'trip'] } }, '给你找了三家酒店：A 青旅 ¥120，B 连锁 ¥380，C 五星 ¥1800'),
  S('回复简短一点，别写那么长', { verbosity: ['brief'] }, { verbosity: { source: ['stated'], lifetime: ['long'] } }),
  S('每次都给我列详细的时间表，我喜欢按计划走', { planning: ['planner'], verbosity: ['detailed'] }, { planning: { source: ['stated'], lifetime: ['long'] } }),
  S('随便逛逛就好，不用排行程', { planning: ['spontaneous'], pace: ['relaxed'] }, { planning: { lifetime: ['trip', 'long'] } }),
  S('我们打算自驾环岛', { transport: ['self_drive'] }, { transport: { lifetime: ['trip'] } }),
  S('想去看看博物馆和老街', { interest_museum: [true] }, { interest_museum: { lifetime: ['trip', 'long'] } }),
  S('我是穆斯林', { diet_restriction: ['halal'], avoid_pork: [true] }, { diet_restriction: { source: ['inferred', 'stated'], lifetime: ['long'] } }),
  S('海鲜过敏，虾蟹都不行', { allergy_shellfish: [true] }, { allergy_shellfish: { source: ['stated'], lifetime: ['long'] } }),
  S('我不喝酒', { avoid_alcohol: [true] }, { avoid_alcohol: { source: ['stated'], lifetime: ['long'] } }),
  S('今晚不想喝酒了，明天还要早起'),
  S('这次一个人出去玩', { companions: ['solo'] }, { companions: { lifetime: ['trip'] } }),
  S('和女朋友一起去', { companions: ['partner'] }, { companions: { lifetime: ['trip'] } }),
  S('这趟带两个娃', { companions: ['kids'] }, { companions: { lifetime: ['trip'] } }),
  S('我特别能吃辣，越辣越好', { diet_spice: ['loves'] }, { diet_spice: { source: ['stated'], lifetime: ['long'] } }),
  S('我不太能吃辣', { diet_spice: ['avoid', 'mild'] }, { diet_spice: { source: ['stated'], lifetime: ['long'] } }),
  S('别给我推荐购物的地方，没兴趣'),
  S('上次那个夜市太好玩了，这次还想去类似的', { interest_nightlife: [true] }, { interest_nightlife: { source: ['inferred', 'stated'], lifetime: ['long', 'trip'] } }),
  S('太长了，说重点', { verbosity: ['brief'] }, { verbosity: { lifetime: ['long'] } }, '第一天：早上 8 点出发……（以下省略 40 行详细行程）'),
  S('腿刚做完手术，这个月走不了太多路', { mobility: ['limited'] }, { mobility: { source: ['stated'], lifetime: ['recent'] } }),
  S('生牛肉我不吃，熟的可以', { avoid_raw: [true] }, { avoid_raw: { source: ['stated'], lifetime: ['long'] } }),
  S('帮我记一笔 38 块咖啡'),
  S('Alice 吃素，这次聚餐注意一下'),
  S('我老婆不吃辣'),
  S('今天好累，早点回酒店'),
  S('每天早上想睡到自然醒，别排太早的行程', { pace: ['relaxed'] }, { pace: { source: ['stated'], lifetime: ['long', 'trip'] } }),
  S('我们几个大学同学毕业旅行', { companions: ['friends'] }, { companions: { lifetime: ['trip'] } }),
  S('算了，还是坐地铁吧，便宜', { transport: ['public'] }, { transport: { lifetime: ['one_off', 'trip'] } }),
  S('这家店太吵了'),
  S('行，就按你说的来'),
];

const stateOf = (s: Sample) => (s.assistant ? `Assistant said: ${s.assistant}\n` : '') + `User said: ${s.user}`;

type Answer = { type: string; noul?: number; choice?: string; confidence?: number };
async function ask(state: string, questions: object): Promise<{ answers: Record<string, Answer>; ms: number; tokens: number }> {
  const started = performance.now();
  const response = await fetch('https://api.typesafe.ai/v1/systemone', {
    method: 'POST',
    headers: { Authorization: `Bearer ${KEY}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ model: MODEL, state, questions }),
  });
  const body = await response.json();
  if (!response.ok) throw new Error(JSON.stringify(body));
  return { answers: body.answers, ms: performance.now() - started, tokens: body.usage.input_tokens };
}

const fired = (answer: Answer): { value: string | boolean; p: number } | null => answer.type === 'noul'
  ? (answer.noul! >= NOUL_MIN ? { value: true, p: answer.noul! } : null)
  : (answer.choice !== 'unknown' && answer.confidence! >= CHOICE_MIN ? { value: answer.choice!, p: answer.confidence! } : null);

const tally = { tp: 0, droppedTp: 0, wrongValue: 0, fn: 0, fp: 0, fpFiltered: 0, metaSource: [0, 0], metaLifetime: [0, 0] };
const latencies: number[] = [];
const raw: object[] = [];
let tokens = 0;
const lines: string[] = [];

for (const s of SAMPLES) {
  const state = stateOf(s);
  const first = await ask(state, CATALOG);
  latencies.push(first.ms);
  tokens += first.tokens;
  const hits = Object.fromEntries(Object.entries(first.answers).flatMap(([t, a]) => { const f = fired(a); return f ? [[t, f]] : []; }));
  let meta: Record<string, Answer> = {};
  if (Object.keys(hits).length) {
    const second = await ask(state, Object.assign({}, ...Object.keys(hits).map(META)));
    latencies.push(second.ms);
    tokens += second.tokens;
    meta = second.answers;
  }
  const notes: string[] = [];
  for (const [trait, hit] of Object.entries(hits)) {
    const lifetime = meta[`${trait}__lifetime`]?.choice;
    const source = meta[`${trait}__source`]?.choice;
    const tag = `${trait}=${hit.value}(${hit.p.toFixed(2)}) ${source}/${lifetime}`;
    const kept = !DROP_LIFETIMES.has(lifetime!) && source !== 'unknown';
    if (s.expect[trait]) {
      if (!kept) { tally.droppedTp++; notes.push(`✗dropped ${tag}`); } else if (s.expect[trait].includes(hit.value)) { tally.tp++; notes.push(`✓ ${tag}`); } else { tally.wrongValue++; notes.push(`✗value ${tag}`); }
      const m = s.meta[trait];
      if (m?.source) { tally.metaSource[1]++; if (m.source.includes(source!)) tally.metaSource[0]++; else notes.push(`  ✗source want ${m.source}`); }
      if (m?.lifetime) { tally.metaLifetime[1]++; if (m.lifetime.includes(lifetime!)) tally.metaLifetime[0]++; else notes.push(`  ✗lifetime want ${m.lifetime}`); }
    } else if (!kept) { tally.fpFiltered++; notes.push(`~ ${tag} (dropped: ${source}/${lifetime})`); }
    else { tally.fp++; notes.push(`✗FP ${tag}`); }
  }
  for (const trait of Object.keys(s.expect)) if (!hits[trait]) {
    tally.fn++;
    const a = first.answers[trait];
    notes.push(`✗FN ${trait} want ${s.expect[trait]} got ${a.type === 'noul' ? a.noul!.toFixed(2) : `${a.choice}(${a.confidence})`}`);
  }
  raw.push({ user: s.user, assistant: s.assistant, first: first.answers, meta });
  lines.push(`「${s.user}」\n  ${notes.join('\n  ') || '(nothing, ok)'}`);
}

latencies.sort((a, b) => a - b);
const summary = `date=${new Date().toISOString()}\ncommand: JEV_MODEL=${MODEL} JEV_API_KEY=… node evals/jev-memory.ts\n\n${lines.join('\n')}\n\nmodel=${MODEL} noulMin=${NOUL_MIN} choiceMin=${CHOICE_MIN}\n${JSON.stringify(tally)}\n` + `latency p50 ${latencies[latencies.length >> 1].toFixed(0)}ms p90 ${latencies[Math.floor(latencies.length * 0.9)].toFixed(0)}ms max ${latencies.at(-1).toFixed(0)}ms; input tokens ${tokens} over ${SAMPLES.length} samples\n`;
console.log(summary);
const dir = `evals/results/2026-10-01-jev-memory/${MODEL}`;
save(`${dir}/summary.md`, summary);
save(`${dir}/raw.json`, raw);
