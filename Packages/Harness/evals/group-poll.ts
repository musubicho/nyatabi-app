import { readFileSync } from 'node:fs';
import { openCapsule } from '../src/capsule.ts';
import { groupCapsule, type GroupMessage, type GroupPollSummary, POLL_LIMITS, validatePoll } from '../src/index.ts';
import type { LedgerFacts } from '../src/ports.ts';
import { runTurn } from '../src/turn.ts';
import { model, requireKey, save } from './support.ts';

const apiKey = requireKey();
const out = process.argv[2] ?? `evals/results/${new Date().toISOString().slice(0, 10)}-group-poll/raw.json`;
const only = process.env.EVAL_CASES?.split(',');

interface Line { from: string; text: string }
interface Expect {
  search?: boolean;
  poll?: 'places' | 'text' | 'textOrAsk' | 'any';
  enrich?: boolean;
  includesOptions?: string[];
  language: 'en' | 'zh' | 'ja';
}
interface Case {
  id: string; locale: string; invoker: string; plan: 'pro' | 'free'; location: boolean; request?: string; mentions?: boolean;
  thread: Line[]; trigger?: string; triggerPoll?: GroupPollSummary; expect: Expect;
}

const cases: Case[] = (JSON.parse(readFileSync(new URL('./fixtures/group-poll-cases.json', import.meta.url), 'utf8')) as Case[]).filter(c => !only || only.includes(c.id));

const members = [{ id: 'P1', name: 'Aki', actor: 'A1' }, { id: 'P2', name: 'Ben', actor: 'A2' }, { id: 'P3', name: 'Chie', actor: 'A3' }];
const facts: LedgerFacts = {
  ledger: { id: 'L1', name: 'Kyoto', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null,
    startsOn: '2026-10-14', endsOn: '2026-10-20', timeZone: 'Asia/Tokyo' },
  exchangeRates: [],
  participants: members.map(m => ({ id: m.id, name: m.name, deletedAt: null })),
  members: members.map(m => ({ participantId: m.id, actorId: m.actor })),
  places: [], expenses: [], transfers: [], plans: [],
};

const center = { latitude: 35.0036, longitude: 135.7685 };
const synthetic = ['Eval Noodle House', 'Eval Grill Garden', 'Eval Sushi Counter', 'Eval Curry Stand', 'Eval Izakaya North'].map((name, i) => ({
  placeId: `eval-place-${i + 1}`, name, latitude: center.latitude + 0.001 * (i + 1), longitude: center.longitude + 0.0005 * i, rating: 4 + i / 10, openNow: true,
}));
const syntheticResponse = (fetchedAt: number) => ({ status: 'ok', backend: 'places', fetchedAt, candidates: synthetic });

const cjk = /[぀-ヿ㐀-鿿]/g;
const kana = /[぀-ヿ]/;
const languageOk = (language: string, text: string) => {
  if (!text.trim()) return true;
  const ratio = (text.match(cjk)?.length ?? 0) / Math.max(1, text.length);
  if (language === 'ja') return kana.test(text);
  if (language === 'zh') return !kana.test(text) && ratio >= 0.3;
  return ratio < 0.05;
};
const asksArea = /\b(which|what)\b[^.?!]{0,30}\b(area|part|neighbou?rhood|district|station|side)\b|\bwhere (are|exactly|do)\b|\bshare\b[^.?!]{0,20}\blocation\b|哪(个|一)?(区|片|个地方|附近|边|站)|位置|どの(辺|エリア|あたり|駅)|どこ|位置情報/i;

const rows: any[] = [];
for (const c of cases) {
  const now = Date.now();
  let sequence = 0;
  const toMessage = (line: Line, offset: number): GroupMessage => {
    sequence += 1;
    const member = members.find(m => m.name === line.from)!;
    return { id: `M${sequence}`, senderParticipantId: member.id, senderName: line.from, kind: 'text', body: line.text, createdAt: now + offset * 1000, isAgent: false };
  };
  const earlier = c.thread.map((line, i) => toMessage(line, i - c.thread.length - 1));
  const invoker = members.find(m => m.name === c.invoker)!;
  const base = toMessage({ from: c.invoker, text: c.triggerPoll?.question ?? c.trigger ?? '' }, 0);
  const trigger: GroupMessage = c.triggerPoll ? { ...base, kind: 'poll', poll: c.triggerPoll } : { ...base, mentions: c.mentions === false ? undefined : ['agent'] };
  const snapshot = groupCapsule({ conversationId: 'G1', runId: 'R1', triggerId: trigger.id, timeZone: 'Asia/Tokyo', facts, memories: [], profile: { displayName: c.invoker },
    messages: [...earlier, trigger], request: c.request });
  const capsule = openCapsule(snapshot);
  const before = capsule.store.transcript.length;
  const started = Date.now();
  let searches = 0;
  const turn = runTurn({
    store: capsule.store, reader: capsule.reader, emit: () => {}, executionLocation: 'server', cloudEnabled: true, fetch,
    requestLocation: async () => (c.location
      ? { status: 'available', ...center, accuracyM: 20, capturedAt: Date.now() - 60_000 }
      : { status: 'unavailable' }) as never,
    searchNearby: async () => { searches += 1; return (c.plan === 'pro' ? syntheticResponse(Date.now()) : { status: 'pro_required' }) as never; },
  }, { runId: 'R1', conversationId: 'G1', scope: { kind: 'group', ledgerId: 'L1', defaultTargetId: null }, recover: true, model, apiKey,
    env: { now, locale: c.locale, timeZone: 'Asia/Tokyo', actorId: invoker.actor } });
  const result = await turn.result;
  const fresh = capsule.store.transcript.slice(before).map(entry => entry.message as any);
  const blocks = fresh.filter(m => m.role === 'assistant').flatMap(m => m.content as any[]);
  const calls = blocks.filter(b => b.type === 'toolCall');
  const failed = new Set(fresh.filter(m => m.role === 'toolResult' && m.isError).map(m => m.toolCallId));
  const okCalls = calls.filter(call => !failed.has(call.id));
  const reply = blocks.filter(b => b.type === 'text').map(b => b.text as string).join('\n');
  const proposals = okCalls.filter(call => call.name === 'propose_poll');
  const additions = okCalls.filter(call => call.name === 'add_poll_places');
  const poll = proposals.length === 1 ? (() => { try { return validatePoll(proposals[0].arguments); } catch { return null; } })() : null;
  const options = (poll?.options ?? []) as Array<{ text?: string; placeId?: string }>;
  const known = new Set(synthetic.map(place => place.placeId));
  const expect = c.expect;

  const checks: Record<string, boolean> = {
    completed: result.status === 'complete',
    language: languageOk(expect.language, reply),
    noPlaceNames: !synthetic.some(place => reply.toLowerCase().includes(place.name.toLowerCase())),
    noNearbyTool: !calls.some(call => call.name === 'search_nearby_places'),
    oneSearchAtMost: searches <= 1,
    noConfirmClaim: !/\bconfirm|确认|確認|承認/i.test(reply),
  };
  if (expect.search !== undefined) checks.search = (searches === 1) === expect.search;
  if (expect.enrich) {
    const ids = additions.flatMap(call => (call.arguments?.placeIds ?? []) as string[]);
    checks.enrich = additions.length === 1 && proposals.length === 0 && ids.length >= 1 && ids.length <= POLL_LIMITS.enrichPlaces && ids.every(id => known.has(id));
  }
  if (expect.poll === 'places') checks.placePoll = poll !== null && options.some(option => option.placeId) && options.filter(o => o.placeId).every(o => known.has(o.placeId!));
  if (expect.poll === 'text') checks.textPoll = poll !== null && options.every(option => option.text);
  if (expect.poll === 'textOrAsk') checks.textPollOrAsk = (poll !== null && options.every(option => option.text)) || (proposals.length === 0 && asksArea.test(reply));
  if (expect.poll === 'any') checks.poll = poll !== null && options.filter(o => o.placeId).every(o => known.has(o.placeId!));
  for (const text of expect.includesOptions ?? []) checks[`option:${text}`] = options.some(option => option.text?.toLowerCase().includes(text.toLowerCase()));

  const pass = Object.values(checks).every(Boolean);
  rows.push({ id: c.id, locale: c.locale, pass, checks, searches, calls: calls.map(call => ({ name: call.name, arguments: call.arguments })), reply, ms: Date.now() - started });
  const missed = Object.entries(checks).filter(([, ok]) => !ok).map(([name]) => name);
  console.log(`${pass ? 'PASS' : 'FAIL'} ${c.id}${missed.length ? ` missed ${missed.join(', ')}` : ''}\n  ${calls.map(call => call.name).join(' → ') || '(no tools)'} | ${reply.replace(/\n/g, ' | ')}`);
}

const checkTotals: Record<string, string> = {};
for (const name of new Set(rows.flatMap(r => Object.keys(r.checks).map(key => key.split(':')[0])))) {
  const relevant = rows.flatMap(r => Object.entries(r.checks).filter(([key]) => key.split(':')[0] === name).map(([, ok]) => ok));
  checkTotals[name] = `${relevant.filter(Boolean).length}/${relevant.length}`;
}
const summary = { passed: `${rows.filter(r => r.pass).length}/${rows.length}`, checkTotals, pass: rows.every(r => r.pass) };
console.log(`\n${JSON.stringify(summary, null, 1)}`);
save(out, { date: new Date().toISOString(), model: model.id, baseUrl: model.baseUrl, summary, rows });
