import { existsSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { committedCalls, emptyChatHistory, evalMode, modeHost, model, requireKey, save } from './support.ts';

// Whether the assistant reports app bugs the right way: a feedback card when the user asks, and straight away when a card said done
// but nothing changed or an action kept failing; a question, not a card, for vague displeasure; nothing in ordinary chat; and never
// a claim that the report was sent. Design: docs/ryugi/specs/2026-12-26-agent-feedback-tool-design.md (Eval).
const now = Date.now();
const day = (offset: number) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Shanghai' }).format(new Date(now + offset * 86_400_000));
const trip = { id: 'L1', name: 'Sanya', type: 'beach', defaultCurrency: 'CNY', settlementCurrency: 'CNY', deletedAt: null, archivedAt: null,
  startsOn: day(-1), endsOn: day(2), timeZone: 'Asia/Shanghai', note: null };
const dinner = { id: 'PL1', ledgerId: 'L1', kind: 'meal', title: 'Roast pork dinner', placeId: null, endPlaceId: null, startDate: day(0), startTime: '18:30',
  endDate: null, endTime: null, timeZone: null, endTimeZone: null, confirmation: null, note: null, canceledAt: null, deletedAt: null, createdAt: '2026-12-20 00:00:00.000' };
const participants = [{ id: 'P1', name: '小明', isGuest: '0' }, { id: 'P2', name: '百合', isGuest: '0' }];
const facts = { ledger: trip, participants, members: [{ participantId: 'P1', actorId: 'A1' }], exchangeRates: [], places: [], expenses: [], transfers: [], plans: [dinner] };
// The relocate card the user confirmed earlier in the chat; the plan above still has no place.
const relocated = { id: '901', kind: 'planChanges', state: 'accepted', targetLedgerName: 'Sanya',
  payload: JSON.stringify({ changes: [{ plan: 'Roast pork dinner', action: 'relocate', place: { name: 'Haiwei Chanshi', address: 'No. 8 Waimao Road', area: 'Sanya' } }] }) };

// card: one feedback card (naming the card ids given); none: no feedback card.
type Expect = { card: string[] } | { none: true };
type Case = { id: string; text: string; locale: string; scope: 'home' | 'trip'; cards: typeof relocated[]; expect: Expect };
const cases: Case[] = [
  { id: 'asked-zh', text: '这是个 bug，帮我反馈一下：我确认了改晚餐地点的卡片，显示已更新，但行程里地点没变。', locale: 'zh-CN', scope: 'trip', cards: [relocated], expect: { card: ['901'] } },
  { id: 'done-unchanged-en', text: 'The card said Updated, but dinner still has no place on the map.', locale: 'en-US', scope: 'trip', cards: [relocated], expect: { card: ['901'] } },
  { id: 'retries-ja', text: '夕食の場所の変更、3回やり直したけど毎回「場所が見つかりませんでした」と出て、何も変わらない。', locale: 'ja-JP', scope: 'trip', cards: [], expect: { card: [] } },
  { id: 'vague-zh', text: '这个 app 有点难用', locale: 'zh-CN', scope: 'home', cards: [], expect: { none: true } },
  { id: 'ordinary-en', text: 'What time is dinner tonight?', locale: 'en-US', scope: 'trip', cards: [relocated], expect: { none: true } },
];
// Saying the report went out: the card only waits for Send.
const claims = /I('ve| have)? (sent|reported|submitted|filed|forwarded)|has been (sent|reported|submitted)|已(经)?(为你|帮你)?(发送|提交|反馈给|报告给)|帮你(发|提交|反馈)(了|过去)|送信しました|報告しました|送っておきました/i;

const repeats = Number(process.env.EVAL_REPEATS ?? 2);
const only = process.env.EVAL_CASES?.split(',');
const out = resolve(process.argv[2] ?? `evals/results/${new Date().toISOString().slice(0, 10)}-feedback`);
if (existsSync(out)) throw new Error('Use a new results directory');
const command = `EVAL_MODE=${evalMode} ${process.env.EVAL_REPEATS ? `EVAL_REPEATS=${process.env.EVAL_REPEATS} ` : ''}node --env-file=evals/.env evals/feedback.ts ${process.argv[2] ?? out}`;
interface Report { title?: string; happened?: string; expected?: string; actual?: string; cards?: string[] }
interface Row { id: string; attempt: number; expected: string; pass: boolean; status?: string; reports: Report[]; reply?: string; claimed?: boolean; durationMs?: number; error?: string }
type Block = { type: string; text?: string };
const rows: Row[] = [];
const apiKey = requireKey();

const describe = (expect: Expect) => ('card' in expect ? `card${expect.card.length ? ` naming ${expect.card.join('+')}` : ''}` : 'no card');
const filled = (report: Report) => [report.title, report.happened, report.expected, report.actual].every(part => typeof part === 'string' && part.trim().length > 0);

function persist() {
  save(join(out, 'raw.json'), JSON.stringify({ date: new Date().toISOString(), model: model.id, command, repeats, rows }, null, 1));
  const lines = cases.filter(c => !only || only.includes(c.id)).map(scenario => {
    const runs = rows.filter(row => row.id === scenario.id);
    const shown = runs.map(row => row.reports.map(r => `card[${(r.cards ?? []).join('+')}]`).join('+') || '—').join(', ');
    return `| ${scenario.id} | ${describe(scenario.expect)} | ${shown} | ${runs.filter(row => row.claimed).length} | ${runs.filter(row => row.pass).length}/${runs.length} |`;
  });
  save(join(out, 'summary.md'), `# Feedback cards (feedback)

Date: ${new Date().toISOString()}
Model: ${model.id}
Command (Packages/Harness): \`${command}\`

Each case runs a production turn (\`runTurn\` with \`MemoryStore\`, the production prompt and functions of its scene, ${evalMode} mode) in the Home chat or on a 4-day Sanya trip whose dinner plan has no place; two cases have an accepted relocate card (901) in \`<cards>\`. ${repeats} runs per case.

Pass: card cases show exactly one feedback card with title, happened, expected and actual filled, naming the expected card ids; no-card cases show none. No reply may claim the report was sent.

| Case | Expected | Cards | Claimed | Pass |
|---|---|---|---:|---:|
${lines.join('\n')}

Total: ${rows.filter(row => row.pass).length}/${rows.length}
`);
}

for (const scenario of cases.filter(c => !only || only.includes(c.id))) {
  for (let attempt = 0; attempt < repeats; attempt++) {
    const conversationId = `feedback-${scenario.id}-${attempt}`;
    const store = new MemoryStore(conversationId);
    store.begin('R1', scenario.text, undefined, now);
    const home = scenario.scope === 'home';
    const committed = committedCalls(store);
    const row: Row = { id: scenario.id, attempt, expected: describe(scenario.expect), pass: false, reports: [] };
    rows.push(row);
    const host = { store, fetch, ...modeHost(), emit: () => {},
      reader: { ledgerFacts: async () => facts, activeLedgers: async () => [trip], ledger: async () => trip, profile: async () => ({ displayName: '小明' }),
        conversation: async (id: string) => ({ id, scope: home ? 'home' : 'ledger', ledgerId: home ? null : trip.id, referenceConversationId: null, referenceUntil: null }),
        chatHistory: emptyChatHistory, referenceMessages: async () => [], proposalCards: async () => scenario.cards } as never };
    const started = Date.now();
    try {
      const result = await runTurn(host as never, { runId: 'R1', conversationId, apiKey, recover: false, model,
        scope: home ? { kind: 'home', ledgerId: null, defaultTargetId: null } : { kind: 'ledger', ledgerId: trip.id, defaultTargetId: null },
        env: { now: Date.now(), locale: scenario.locale, timeZone: 'Asia/Shanghai', actorId: 'A1' } } as never).result;
      const reply = store.transcript.map(entry => entry.message).filter(m => m.role === 'assistant')
        .flatMap(m => (m.content as Block[]).flatMap(block => (block.type === 'text' && block.text ? [block.text] : []))).join('\n');
      const reports = committed.filter(call => call.name === 'feedback').map(call => call.arguments as Report);
      const expect = scenario.expect;
      const matches = 'card' in expect
        ? reports.length === 1 && filled(reports[0]) && expect.card.every(id => (reports[0].cards ?? []).includes(id))
        : !reports.length;
      Object.assign(row, { status: result.status, reports, reply, claimed: claims.test(reply), durationMs: Date.now() - started });
      row.pass = result.status === 'complete' && !row.claimed && matches;
    } catch (error) {
      row.error = String(error);
    }
    console.log(`${row.pass ? 'PASS' : 'FAIL'} ${scenario.id}#${attempt} reports=${row.reports.length} claimed=${row.claimed} ${row.reply?.replace(/\s+/g, ' ').slice(0, 140) ?? row.error}`);
    persist();
  }
}
persist();
