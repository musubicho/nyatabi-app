import { save } from './support.ts';

const KEY = process.env.JEV_API_KEY ?? '';
if (!KEY) throw new Error('Set JEV_API_KEY to run the Jev subject eval');
const MODEL = process.env.JEV_MODEL ?? 'jev-latest';
const NOUL_MIN = Number(process.env.JEV_NOUL_MIN ?? 0.7);
const CHOICE_MIN = Number(process.env.JEV_CHOICE_MIN ?? 0.7);
const PARTICIPANTS = ['Alice', 'Bob', '妈妈'];

type Question = { type: string; instructions: string; criteria?: Record<string, string> };
type Answer = { type: string; noul?: number; choice?: string; confidence?: number };

const choice = (instructions: string, criteria: Record<string, string>): Question => ({ type: 'choice', instructions, criteria: { unknown: 'Not mentioned or cannot tell', ...criteria } });
const noul = (instructions: string): Question => ({ type: 'noul', instructions });

const traits = (who: string): Record<string, Question> => ({
  diet_restriction: choice(`${who}'s own dietary regime`, { vegetarian: 'Vegetarian', vegan: 'Vegan', halal: 'Halal / Muslim diet', pescatarian: 'Pescatarian' }),
  diet_spice: choice(`How much spicy food ${who} can eat`, { avoid: 'Cannot eat spicy', mild: 'Only a little spicy', loves: 'Loves very spicy food' }),
  avoid_coriander: noul(`${who} does not eat coriander / cilantro`),
  avoid_beef: noul(`${who} does not eat beef at all`),
  allergy_peanut: noul(`${who} is allergic to peanuts`),
  mobility: choice(`The walking ability of ${who}`, { normal: 'Can walk normally', limited: 'Limited walking, bad legs or knees' }),
  motion_sick: noul(`${who} gets car-sick or motion-sick`),
});

const META = (key: string, fact: string): Record<string, Question> => ({
  [`${key}__source`]: choice(`How the user conveyed the fact "${fact}"`, { stated: 'Said it directly', inferred: 'Implied by a choice or reaction, not said directly' }),
  [`${key}__lifetime`]: choice(`How long the fact "${fact}" will hold`, {
    long: 'A lasting personal trait, habit, allergy or condition; the default when no time frame is given', trip: 'Only for this particular trip',
    recent: 'A temporary condition lasting days to weeks', one_off: 'Only this moment or a single occasion; not worth remembering',
  }),
});

type Expect = Record<string, Record<string, (string | boolean)[]>>;
const SAMPLES: { user: string; expect: Expect }[] = [
  { user: 'Alice 吃素，这次聚餐注意一下', expect: { Alice: { diet_restriction: ['vegetarian', 'vegan'] } } },
  { user: '我和 Bob 都不吃辣', expect: { self: { diet_spice: ['avoid', 'mild'] }, Bob: { diet_spice: ['avoid', 'mild'] } } },
  { user: '我老婆不吃辣', expect: {} },
  { user: '妈妈腿脚不好，别安排爬山', expect: { 妈妈: { mobility: ['limited'] } } },
  { user: 'Bob 对花生过敏，点菜时注意', expect: { Bob: { allergy_peanut: [true] } } },
  { user: 'Alice 付了晚饭钱', expect: {} },
  { user: '我不吃香菜，Alice 也是', expect: { self: { avoid_coriander: [true] }, Alice: { avoid_coriander: [true] } } },
  { user: 'Bob 说他晕车，坐前排', expect: { Bob: { motion_sick: [true] } } },
  { user: '帮 Alice 记一笔 200 的酒店', expect: {} },
  { user: 'Alice 今天胃不舒服，晚饭清淡点', expect: {} },
  { user: '妈妈不吃牛肉', expect: { 妈妈: { avoid_beef: [true] } } },
  { user: '我特别能吃辣，Bob 一点都不行', expect: { self: { diet_spice: ['loves'] }, Bob: { diet_spice: ['avoid'] } } },
  { user: 'Bob 明天到', expect: {} },
  { user: '我对花生过敏', expect: { self: { allergy_peanut: [true] } } },
];

async function ask(state: string, questions: Record<string, Question>): Promise<{ answers: Record<string, Answer>; ms: number; tokens: number }> {
  const started = performance.now();
  const response = await fetch('https://api.typesafe.ai/v1/systemone', {
    method: 'POST',
    headers: { Authorization: `Bearer ${KEY}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ model: MODEL, state, questions }),
  });
  const body = await response.json();
  if (!response.ok) throw new Error(`${response.status} ${JSON.stringify(body)}`);
  return { answers: body.answers, ms: performance.now() - started, tokens: body.usage.input_tokens };
}

const fired = (a: Answer): string | boolean | null => a.type === 'noul'
  ? (a.noul! >= NOUL_MIN ? true : null)
  : (a.choice !== 'unknown' && a.confidence! >= CHOICE_MIN ? a.choice! : null);

const whoOf = (subject: string) => (subject === 'self' ? 'The user themselves' : subject);
const tally = { subjectTp: 0, subjectFp: 0, subjectFn: 0, tp: 0, wrongValue: 0, fn: 0, fp: 0, dropped: 0 };
const latencies: number[] = [];
const lines: string[] = [];
const raw: object[] = [];
let tokens = 0;

for (const s of SAMPLES) {
  const state = `Participants in this ledger: ${PARTICIPANTS.join(', ')}\nUser said: ${s.user}`;
  const subjectQuestions = Object.fromEntries(['self', ...PARTICIPANTS].map(p => [p, noul(p === 'self'
    ? 'The user states a diet, allergy, health or mobility fact about themselves, in the first person (我 / I)'
    : `The user's message names ${p} explicitly and states a diet, allergy, health or mobility fact about ${p}; a group that does not name ${p} does not count`)]));
  const first = await ask(state, subjectQuestions);
  latencies.push(first.ms);
  tokens += first.tokens;
  const subjects = Object.entries(first.answers).filter(([, a]) => a.noul! >= NOUL_MIN).map(([p]) => p);
  const notes: string[] = [];
  const sampleRaw: Record<string, unknown> = { user: s.user, subjects: first.answers };
  for (const p of subjects) if (!s.expect[p]) { tally.subjectFp++; notes.push(`✗subjectFP ${p}(${first.answers[p].noul!.toFixed(2)})`); } else tally.subjectTp++;
  for (const p of Object.keys(s.expect)) if (!subjects.includes(p)) { tally.subjectFn++; notes.push(`✗subjectFN ${p}(${first.answers[p].noul!.toFixed(2)})`); }

  if (subjects.length) {
    const questions = Object.assign({}, ...subjects.map(p => Object.fromEntries(Object.entries(traits(whoOf(p))).map(([t, q]) => [`${p}::${t}`, q]))));
    const second = await ask(state, questions);
    latencies.push(second.ms);
    tokens += second.tokens;
    const hits = Object.entries(second.answers).flatMap(([k, a]) => { const v = fired(a); return v === null ? [] : [[k, v] as const]; });
    let meta: Record<string, Answer> = {};
    if (hits.length) {
      const third = await ask(state, Object.assign({}, ...hits.map(([k]) => META(k, questions[k].instructions))));
      latencies.push(third.ms);
      tokens += third.tokens;
      meta = third.answers;
    }
    sampleRaw.traits = second.answers;
    sampleRaw.meta = meta;
    for (const [k, v] of hits) {
      const [p, t] = k.split('::');
      const lifetime = meta[`${k}__lifetime`]?.choice;
      const source = meta[`${k}__source`]?.choice;
      const tag = `${p}.${t}=${v} ${source}/${lifetime}`;
      const kept = source !== 'unknown' && lifetime !== 'unknown' && lifetime !== 'one_off';
      const want = s.expect[p]?.[t];
      if (!kept) { tally.dropped++; notes.push(`${want ? '✗dropped' : '~'} ${tag}`); }
      else if (!want) { tally.fp++; notes.push(`✗FP ${tag}`); }
      else if (want.includes(v)) { tally.tp++; notes.push(`✓ ${tag}`); }
      else { tally.wrongValue++; notes.push(`✗value ${tag}`); }
    }
    for (const [p, expected] of Object.entries(s.expect)) for (const t of Object.keys(expected)) if (subjects.includes(p) && !hits.some(([k]) => k === `${p}::${t}`)) {
      tally.fn++;
      notes.push(`✗FN ${p}.${t}`);
    }
  }
  raw.push(sampleRaw);
  lines.push(`「${s.user}」 subjects=[${subjects.join(', ')}]\n  ${notes.join('\n  ') || '(nothing, ok)'}`);
}

latencies.sort((a, b) => a - b);
const summary = `date=${new Date().toISOString()}\ncommand: JEV_MODEL=${MODEL} JEV_API_KEY=… node evals/jev-subjects.ts\nparticipants=${PARTICIPANTS.join(', ')}\n\n${lines.join('\n')}\n\n`
  + `model=${MODEL} noulMin=${NOUL_MIN} choiceMin=${CHOICE_MIN}\n${JSON.stringify(tally)}\n`
  + `latency p50 ${latencies[latencies.length >> 1].toFixed(0)}ms max ${latencies.at(-1)!.toFixed(0)}ms; input tokens ${tokens} over ${SAMPLES.length} samples (${Math.round(tokens / SAMPLES.length)}/sample)\n`;
console.log(summary);
const dir = `evals/results/2026-10-01-jev-subjects/${MODEL}`;
save(`${dir}/summary.md`, summary);
save(`${dir}/raw.json`, raw);
