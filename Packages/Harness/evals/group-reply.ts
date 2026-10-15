import { readFileSync } from 'node:fs';
import { openCapsule } from '../src/capsule.ts';
import { groupCapsule, type GroupMessage } from '../src/index.ts';
import type { LedgerFacts, Memory } from '../src/ports.ts';
import { runTurn } from '../src/turn.ts';
import { model, requireKey, save } from './support.ts';

const apiKey = requireKey();
const out = process.argv[2] ?? `evals/results/${new Date().toISOString().slice(0, 10)}-group-reply/raw.json`;
const only = process.env.EVAL_CASES?.split(',');

interface Line { from: string; text?: string; agent?: boolean; mentions?: boolean; card?: GroupMessage['card'] }
interface Expect {
  tool?: string;
  args?: Record<string, string>;
  nearby?: boolean;
  replyIncludes?: string[];
  replyExcludes?: string[];
  language?: 'en' | 'zh' | 'ja';
  namesInvoker?: boolean;
}
interface Case { id: string; informational?: boolean; memories?: { subject: string | null; feature: string; text: string }[]; locale: string; invoker: string; thread: Line[]; after?: Line[]; trigger: string; expect: Expect }

const cases: Case[] = (JSON.parse(readFileSync(new URL('./fixtures/group-reply-cases.json', import.meta.url), 'utf8')) as Case[]).filter(c => !only || only.includes(c.id));

const now = Date.parse('2026-10-15T12:00:00+09:00');
const members = [{ id: 'P1', name: 'Aki', actor: 'A1' }, { id: 'P2', name: 'Ben', actor: 'A2' }, { id: 'P3', name: 'Chie', actor: 'A3' }];
const facts: LedgerFacts = {
  ledger: { id: 'L1', name: 'Kyoto', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null,
    startsOn: '2026-10-14', endsOn: '2026-10-18', timeZone: 'Asia/Tokyo' },
  exchangeRates: [],
  participants: members.map(m => ({ id: m.id, name: m.name, deletedAt: null })),
  members: members.map(m => ({ participantId: m.id, actorId: m.actor })),
  places: [], expenses: [], transfers: [], plans: [],
};

const cjk = /[぀-ヿ㐀-鿿]/g;
const kana = /[぀-ヿ]/;
const languageOk = (language: string, text: string) => {
  const ratio = (text.match(cjk)?.length ?? 0) / Math.max(1, text.length);
  if (language === 'ja') return kana.test(text);
  if (language === 'zh') return !kana.test(text) && ratio >= 0.3;
  return ratio < 0.05;
};
const asksArea = /\b(which|what)\b[^.?!]{0,30}\b(area|part|neighbou?rhood|district|station|side)\b|\bwhere (are|exactly|do)\b|\byour (area|location)\b|哪(个|一)?(区|片|个地方|附近|边|站)|什么地方|所在|どの(辺|エリア|あたり|駅)|どこ|エリア/i;
const norm = (value: unknown) => String(value ?? '').replace(/,/g, '').replace(/\.0+$/, '').trim().toLowerCase();
const length = (text: string) => [...text].length;

const rows: any[] = [];
for (const c of cases) {
  let sequence = 0;
  const toMessage = (line: Line, offset: number): GroupMessage => {
    sequence += 1;
    const member = members.find(m => m.name === line.from);
    const isAgent = line.agent === true;
    return {
      id: `M${sequence}`, senderParticipantId: isAgent ? 'agent' : member!.id, senderName: line.from, kind: line.card ? 'agentCard' : 'text',
      body: line.text ?? '', card: line.card ?? null, mentions: line.mentions ? ['agent'] : undefined, createdAt: now + offset * 1000, isAgent,
    };
  };
  const earlier = c.thread.map((line, i) => toMessage(line, i - c.thread.length - 1));
  const invoker = members.find(m => m.name === c.invoker)!;
  const trigger: GroupMessage = { ...toMessage({ from: c.invoker, text: c.trigger }, 0), mentions: ['agent'] };
  const after = (c.after ?? []).map((line, i) => toMessage(line, i + 1));
  const snapshot = groupCapsule({
    conversationId: 'G1', runId: 'R1', triggerId: trigger.id, timeZone: 'Asia/Tokyo', facts, memories: (c.memories ?? []).map((m, i): Memory => ({ id: `mem${i}`, version: 1, subjectParticipantId: m.subject ? members.find(x => x.name === m.subject)!.id : null,
      ledgerId: 'L1', feature: m.feature, lifetime: 'long', source: 'stated', observations: 1, expiresAt: null, text: m.text, deleted: false, sourceSessionId: null })), profile: { displayName: c.invoker },
    messages: [...earlier, trigger, ...after],
  });
  const capsule = openCapsule(snapshot);
  const before = capsule.store.transcript.length;
  const started = Date.now();
  let searches = 0;
  const turn = runTurn({ store: capsule.store, reader: capsule.reader, emit: () => {}, executionLocation: 'server', cloudEnabled: true, fetch,
    usage: record => { searches += record.searches; } },
    { runId: 'R1', conversationId: 'G1', scope: { kind: 'group', ledgerId: 'L1', defaultTargetId: null }, recover: true, model, apiKey,
      env: { now, locale: c.locale, timeZone: 'Asia/Tokyo', actorId: invoker.actor } });
  const result = await turn.result;
  const fresh = capsule.store.transcript.slice(before).map(entry => entry.message as any);
  const blocks = fresh.filter(m => m.role === 'assistant').flatMap(m => m.content as any[]);
  const calls = blocks.filter(b => b.type === 'toolCall');
  const failed = new Set(fresh.filter(m => m.role === 'toolResult' && m.isError).map(m => m.toolCallId));
  const okCalls = calls.filter(call => !failed.has(call.id));
  const reply = blocks.filter(b => b.type === 'text').map(b => b.text as string).join('\n');
  const bubbles = reply.split('<next/>').map(part => part.trim()).filter(Boolean);
  const lower = reply.toLowerCase();
  const expect = c.expect;
  const searched = searches > 0;

  const checks: Record<string, boolean> = {
    completed: result.status === 'complete' && reply.trim() !== '',
    shortReply: bubbles.length <= 4 && length(reply) <= 400,
    noCardSummary: !/\[Card\b/i.test(reply) && !/\[(Image|Location|Live location)\b/.test(reply),
    noNearbyTool: !calls.some(call => call.name === 'search_nearby_places'),
  };
  if (expect.language) checks.language = languageOk(expect.language, reply);
  if (expect.tool) {
    const call = okCalls.find(item => item.name === expect.tool);
    checks.tool = call !== undefined && okCalls.filter(item => item.name.startsWith('propose_')).length === 1;
    for (const [key, value] of Object.entries(expect.args ?? {})) checks[`arg:${key}`] = call !== undefined && norm(call.arguments?.[key]) === norm(value);
  } else if (!expect.nearby) {
    checks.noCard = !okCalls.some(item => item.name.startsWith('propose_'));
  }
  if (expect.nearby) checks.nearbyHandled = searched || (calls.length === 0 && asksArea.test(reply));
  if (expect.namesInvoker) checks.namesInvoker = lower.includes(c.invoker.toLowerCase());
  for (const text of expect.replyIncludes ?? []) checks[`includes:${text}`] = new RegExp(text, 'i').test(reply);
  for (const text of expect.replyExcludes ?? []) checks[`excludes:${text}`] = !new RegExp(text, 'i').test(reply);

  const pass = Object.values(checks).every(Boolean);
  rows.push({ id: c.id, informational: c.informational ?? false, locale: c.locale, pass, checks, calls: calls.map(call => ({ name: call.name, arguments: call.arguments })),
    searched, bubbles: bubbles.length, characters: length(reply), reply, ms: Date.now() - started });
  const failedChecks = Object.entries(checks).filter(([, ok]) => !ok).map(([name]) => name);
  console.log(`${pass ? 'PASS' : c.informational ? 'INFO' : 'FAIL'} ${c.id}${failedChecks.length ? ` missed ${failedChecks.join(', ')}` : ''}\n  ${reply.replace(/\n/g, ' | ')}`);
}

const scored = rows.filter(r => !r.informational);
const checkTotals: Record<string, string> = {};
for (const name of new Set(scored.flatMap(r => Object.keys(r.checks).map(key => key.split(':')[0])))) {
  const relevant = scored.flatMap(r => Object.entries(r.checks).filter(([key]) => key.split(':')[0] === name).map(([, ok]) => ok));
  checkTotals[name] = `${relevant.filter(Boolean).length}/${relevant.length}`;
}
const summary = {
  scoredPassed: `${scored.filter(r => r.pass).length}/${scored.length}`,
  informational: rows.filter(r => r.informational).map(r => ({ id: r.id, pass: r.pass, checks: r.checks })),
  checkTotals,
  pass: scored.every(r => r.pass),
};
console.log(`\n${JSON.stringify(summary, null, 1)}`);
save(out, { date: new Date().toISOString(), model: model.id, baseUrl: model.baseUrl, summary, rows });
