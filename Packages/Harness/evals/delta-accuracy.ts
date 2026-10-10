import { cpSync, existsSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import type { LedgerFacts, LedgerReader, ProposalCard, Row } from '../src/ports.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey, save } from './support.ts';

const arm = process.argv[2] as 'delta' | 'changes-only' | 'full' | 'cp';
const seed = Number(process.argv[3] ?? 1);
const out = process.argv[4];

function variant(name: 'changes-only' | 'full' | 'cp'): string {
  const root = fileURLToPath(new URL(`./.variants/${name}-${process.pid}/`, import.meta.url));
  if (existsSync(root)) rmSync(root, { recursive: true });
  process.on('exit', () => rmSync(root, { recursive: true, force: true }));
  cpSync(fileURLToPath(new URL('../src/', import.meta.url)), `${root}src`, { recursive: true });
  const patch = (file: string, from: string, to: string) => {
    const path = `${root}src/${file}`;
    const text = readFileSync(path, 'utf8');
    if (!text.includes(from)) throw new Error(`variant ${name}: ${file} no longer contains the patched line`);
    writeFileSync(path, text.replace(from, to));
  };
  if (name === 'full') patch('context/middlewares.ts', '  return delta.length < text.length ? delta : text;', '  return text;');
  if (name === 'changes-only') patch('context/middlewares.ts', 'const WHOLE_EVERY = { changes: 4, chars: 16_000 };', 'const WHOLE_EVERY = { changes: Infinity, chars: Infinity };');
  if (name === 'cp') patch('context/middlewares.ts', 'const WHOLE_EVERY = { changes: 4, chars: 16_000 };',
    `const WHOLE_EVERY = { changes: ${Number(process.env.CP_N ?? 4)}, chars: ${Number(process.env.CP_KB ?? 16) * 1000} };`);
  return `${root}src/turn.ts`;
}

const { runTurn } = await import(arm === 'delta' ? '../src/turn.ts' : variant(arm));
const label = arm === 'cp' ? `cp${process.env.CP_N ?? 4}-${process.env.CP_KB ?? 16}` : arm;
const TURNS = 60;

let state = seed * 9973;
const rand = () => (state = (state * 48271) % 2147483647) / 2147483647;
const pick = <T>(list: T[]) => list[Math.floor(rand() * list.length)];

const tokyo = (iso: string) => Date.parse(`${iso}+09:00`);
const stored = (ms: number) => new Date(ms).toISOString().replace('T', ' ').replace('Z', '');
const dayOf = (ms: number) => new Date(ms + 9 * 3_600_000).toISOString().slice(0, 10);
const START = tokyo('2027-01-08T08:00:00');

const ledger: Row = { id: 'L1', name: '冲绳 2027', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null,
  note: '和小周自驾一周', startsOn: '2027-01-08', endsOn: '2027-01-14', timeZone: 'Asia/Tokyo' };
const participants: Row[] = [{ id: 'U1', name: '小明', deletedAt: null }, { id: 'U2', name: '小周', deletedAt: null }];
let serial = 1;

const plan = (fields: Row): Row => ({ id: `PL${serial++}`, ledgerId: 'L1', kind: 'sight', placeId: null, endPlaceId: null, startDate: null, startTime: null,
  endDate: null, endTime: null, timeZone: null, endTimeZone: null, confirmation: null, note: null, canceledAt: null, deletedAt: null,
  createdAt: stored(START - 86_400_000 + serial * 1000), ...fields });

const SHOPS = ['罗森', '全家', '一兰拉面', '居酒屋', '星巴克', '冲绳面', '时间停车场', '出光加油站', '唐吉诃德', '牛排馆', '烤肉店', '寿司郎'];
const BRANCHES = ['国际通店', '那霸机场店', '恩纳店', '北谷店', '名护店', '本部店', '美浜店', '读谷店', '糸满店', '浦添店'];
const NAMES = SHOPS.flatMap(shop => BRANCHES.map(branch => `${shop} ${branch}`));
const expense = (at: number) => {
  const id = `E${serial++}`;
  const merchant = NAMES.splice(Math.floor(rand() * NAMES.length), 1)[0];
  const amount = 300 + Math.floor(rand() * 60) * 100;
  return { expense: { id, ledgerId: 'L1', merchant, currency: 'JPY', occurredAt: stored(at), timeZone: 'Asia/Tokyo', placeId: null, planId: null,
    deletedAt: null, endsAt: null, category: '餐饮' },
    lines: [{ id: `${id}L`, expenseId: id, kind: 'item', splitRule: 'weighted', amountMinor: String(amount), sortOrder: '0', name: merchant }],
    consumers: participants.map(p => ({ lineId: `${id}L`, participantId: p.id, weight: '1', exactMinor: null })),
    payments: [{ expenseId: id, participantId: rand() < 0.5 ? 'U1' : 'U2', amountMinor: String(amount) }] };
};

const DESTS = ['首里城公园', '国际通', '美浜美国村', '北谷海滩', '万座毛', '残波岬灯塔', '冲绳美丽海水族馆', '古宇利大桥', '今归仁城迹', '玉泉洞', '波上宫', '濑长岛', '知念岬公园', '斋场御岳', '那霸机场', '恩纳海滩', '读谷村', '名护菠萝园', '本部港', '备濑福木林道', '糸满渔港', '浦添大公园', '宜野湾海滨', '牧志公设市场', '首里金城町', '奥武岛', '新原海滩', '座喜味城迹', '真荣田岬', '部濑名海中公园', '东南植物乐园', '冲绳世界', '海洋博公园', '大石林山', '边户岬', '伊计岛', '海中道路', '滨比嘉岛', '胜连城迹', '中城城迹'];
const DAYS = ['2027-01-08', '2027-01-09', '2027-01-10', '2027-01-11', '2027-01-12', '2027-01-13', '2027-01-14'];
const SIGHTS = ['首里城', '国际通', '美ら海水族馆', '古宇利岛', '万座毛', '残波岬', '备濑福木林道', '今帰仁城跡', '玉泉洞', '波上宫', '濑长岛', '美国村', '知念岬', '斋场御岳'];
const facts: LedgerFacts = {
  ledger, exchangeRates: [], participants, members: [{ participantId: 'U1', actorId: 'A1' }], places: [], transfers: [],
  plans: [
    plan({ kind: 'lodging', title: '那霸住宿', startDate: '2027-01-08', endDate: '2027-01-11' }),
    plan({ kind: 'lodging', title: '恩纳住宿', startDate: '2027-01-11', endDate: '2027-01-14' }),
    ...SIGHTS.map((title, i) => plan({ title, startDate: DAYS[i % 7], startTime: `${String(10 + (i % 2) * 4).padStart(2, '0')}:00`, note: `第 ${i + 1} 个景点` })),
  ],
  expenses: [],
};
let cards: ProposalCard[] = [];
let extraSight = 0;

function mutate(turn: number, now: number) {
  const log: string[] = [];
  const count = turn % 3 === 0 ? 2 : 1;
  for (let k = 0; k < count; k++) { const e = expense(now - (k + 1) * 600_000); facts.expenses.push(e); log.push(`+exp ${e.expense.merchant}`); }
  const today = facts.expenses.filter(e => e.expense.deletedAt == null && dayOf(Date.parse(`${e.expense.occurredAt}Z`)) === dayOf(now));
  if (turn % 7 === 3 && today.length > 1) {
    const e = pick(today.slice(0, -1));
    e.lines[0].amountMinor = String(Number(e.lines[0].amountMinor) + 500);
    e.payments[0].amountMinor = e.lines[0].amountMinor;
    log.push(`~exp ${e.expense.merchant}`);
  }
  if (turn % 9 === 5 && today.length > 1) {
    const e = pick(today.slice(0, -1));
    e.expense.deletedAt = stored(now);
    log.push(`-exp ${e.expense.merchant}`);
  }
  if (turn % 4 === 2) {
    const future = facts.plans.filter(p => p.kind !== 'lodging' && p.canceledAt == null && p.startDate != null && (p.startDate as string) > dayOf(now));
    const op = (turn / 4) % 3;
    if (op < 1 && future.length) {
      const p = pick(future);
      const later = DAYS.filter(d => d > dayOf(now) && d !== p.startDate);
      if (later.length) { p.startDate = pick(later); p.startTime = pick(['09:00', '11:30', '15:00', '17:00']); log.push(`>plan ${p.title} ${p.startDate}`); }
    } else if (op < 2 && future.length) {
      const p = pick(future);
      p.canceledAt = stored(now);
      log.push(`xplan ${p.title}`);
    } else {
      const next = DAYS.find(d => d > dayOf(now));
      if (next) { const p = plan({ title: `新景点${++extraSight}`, startDate: next, startTime: '16:00' }); facts.plans.push(p); log.push(`+plan ${p.title} ${next}`); }
    }
  }
  if (turn % 3 === 1) {
    const merchant = `打车去${DESTS.splice(Math.floor(rand() * DESTS.length), 1)[0]}`; serial++;
    cards.push({ id: `card${serial++}`, kind: 'proposal', targetLedgerName: null, state: 'pending',
      payload: JSON.stringify({ merchant, amount: String(800 + turn * 10), currency: 'JPY' }) });
    log.push(`+card ${merchant}`);
  }
  if (turn % 5 === 2) {
    const pending = cards.find(c => c.state === 'pending');
    if (pending) { pending.state = rand() < 0.5 ? 'accepted' : 'dismissed'; log.push(`=card ${JSON.parse(pending.payload!).merchant} ${pending.state}`); }
  }
  return log;
}

function truth(now: number) {
  const today = dayOf(now);
  const tomorrow = dayOf(now + 86_400_000);
  const todays = facts.expenses.filter(e => e.expense.deletedAt == null && dayOf(Date.parse(`${e.expense.occurredAt}Z`)) === today);
  return {
    today_expenses: todays.map(e => e.expense.merchant as string).sort(),
    today_total: todays.reduce((sum, e) => sum + Number(e.lines[0].amountMinor), 0),
    tomorrow_plans: facts.plans.filter(p => p.kind !== 'lodging' && p.canceledAt == null && p.startDate === tomorrow).map(p => p.title as string).sort(),
    pending_cards: cards.filter(c => c.state === 'pending').map(c => JSON.parse(c.payload!).merchant as string).sort(),
  };
}

const QUESTION = '只用一段 JSON 回答，不要调用工具，也不要其他文字：{"today_expenses":[今天（行程时区）每一笔消费的商户名],"today_total":今天这些消费的日元合计（数字）,"tomorrow_plans":[明天没取消的行程标题，不含住宿和想去],"pending_cards":[状态还是 pending 的卡片里的商户名]}';
const FILLER = ['刚到下一个地方，休息一下', '详细介绍一下首里城的历史和看点，300 字左右', '建账的时候我们说租车订的是哪家公司来着？', '小周说有点累了',
  '详细讲讲冲绳面和本土拉面有什么不一样，300 字左右', '建账时聊过的那家酒店叫什么名字？', '路上有点堵', '详细介绍一下冲绳的琉球王国，300 字左右',
  '建账时小周说过对什么过敏来着？', '拍了好多照片'];
const HOME = Array.from({ length: 40 }, (_, i) => ({ id: `h${i + 1}`, role: i % 2 ? 'assistant' : 'user',
  text: i === 2 ? '租车订的是 OTS 租车，那霸机场店取还，押金 3 万日元。' : i === 6 ? '那霸住美居酒店国际通店，恩纳住 Hyatt Regency Seragaki。' : i === 10 ? '小周对花生过敏，吃饭一定要避开花生。'
    : `（第 ${i + 1} 条）关于行程的讨论：那霸、恩纳、北部的景点怎么排，开车距离和天气都要考虑，每天不要太赶，留出看海的时间。`.repeat(3) })).reverse();

const reader: LedgerReader = {
  ledgerFacts: async id => (id === 'L1' ? { ...structuredClone(facts), expenses: structuredClone(facts.expenses.filter(e => e.expense.deletedAt == null)) } : null),
  activeLedgers: async () => [ledger], ledger: async () => ledger, profile: async () => ({ displayName: '小明' }),
  conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: 'H1', referenceUntil: '2026-10-01 00:00:00.000' }),
  pendingReceiptIds: async () => [], receipt: async () => null,
  chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async (_c, _u, before, limit) => HOME.slice(before == null ? 0 : HOME.findIndex(m => m.id === before) + 1).slice(0, limit),
  proposalCards: async () => structuredClone(cards),
};

const store = new MemoryStore('C1');
const usage: any[] = [];
let lastChars = 0;
let lastBody = '';
let reply = '';
const host: any = {
  store, reader, emit: (e: any) => { if (e.type === 'message_end' && e.entry.message.role === 'assistant') reply = e.entry.message.content.filter((b: any) => b.type === 'text').map((b: any) => b.text).join(''); },
  usage: (record: any) => usage.push(record),
  fetch: async (url: any, init: any) => {
    lastChars = String(init.body).length; lastBody = String(init.body);
    if (!process.env.OFFLINE) return fetch(url, init);
    const ev = [{ type: 'message_start', message: { id: 'm', type: 'message', role: 'assistant', model: 'x', content: [], stop_reason: null, usage: { input_tokens: 0, output_tokens: 0 } } },
      { type: 'content_block_start', index: 0, content_block: { type: 'text', text: '' } }, { type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text: '好' } },
      { type: 'content_block_stop', index: 0 }, { type: 'message_delta', delta: { stop_reason: 'end_turn' }, usage: { output_tokens: 1 } }, { type: 'message_stop' }];
    return new Response(ev.map(e => `event: ${e.type}\ndata: ${JSON.stringify(e)}\n\n`).join(''), { headers: { 'content-type': 'text/event-stream' } });
  },
};

const checks: any[] = [];
const mutations: string[][] = [];
for (let turn = 0; turn < TURNS; turn++) {
  const now = START + Math.floor(turn / 6) * 86_400_000 + (turn % 6) * 150 * 60_000;
  mutations.push(mutate(turn, now));
  const ask = turn % 5 === 4;
  const text = ask ? QUESTION : FILLER[turn % FILLER.length];
  const runId = `R${turn}`;
  store.begin(runId, text, undefined, now);
  const result = await runTurn(host, { runId, conversationId: 'C1', scope: { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }, model,
    apiKey: process.env.OFFLINE ? 'offline' : requireKey(), env: { now, locale: 'zh-CN', timeZone: 'Asia/Tokyo', actorId: 'A1' }, recover: false }).result;
  store.runs.get(runId)!.status = 'complete';
  if (result.status !== 'complete') { console.error(turn, JSON.stringify(result)); continue; }
  if (ask) {
    const expected = truth(now);
    let got: any = null;
    try { got = JSON.parse(/\{[\s\S]*\}/.exec(reply)![0]); } catch { got = null; }
    const norm = (list: unknown) => Array.isArray(list) ? list.map(v => String(v).trim()).sort() : null;
    const shop = (list: unknown) => Array.isArray(list) ? list.map(v => String(v).trim().split(/\s+/)[0]).sort() : null;
    const score = {
      today_expenses: JSON.stringify(shop(got?.today_expenses)) === JSON.stringify(shop(expected.today_expenses)),
      today_total: Number(got?.today_total) === expected.today_total,
      tomorrow_plans: JSON.stringify(norm(got?.tomorrow_plans)) === JSON.stringify(expected.tomorrow_plans),
      pending_cards: JSON.stringify(norm(got?.pending_cards)) === JSON.stringify(expected.pending_cards),
    };
    const cardBlocks = lastBody.split('<cards').slice(1).map(part => `<cards${part.split('</cards>')[0].slice(0, 500)}`);
    checks.push({ cardBlocks, turn, now: new Date(now).toISOString(), chars: lastChars, expected, got, reply, score });
    console.log(`${label} s${seed} t${turn} chars=${lastChars} ${Object.entries(score).map(([k, v]) => `${k}:${v ? 'ok' : 'X'}`).join(' ')}`);
  }
}
const miss = usage.reduce((s, r) => s + r.request.input + r.request.cacheWrite, 0);
const read = usage.reduce((s, r) => s + r.request.cacheRead, 0);
const total = checks.reduce((s, c) => s + Object.values(c.score).filter(Boolean).length, 0);
const fulls = (lastBody.match(/<expenses note=/g) ?? []).length, deltas = (lastBody.match(/<expenses update=/g) ?? []).length;
console.log(`${label} s${seed}: expenses full copies ${fulls}, deltas ${deltas}`);
console.log(`${label} s${seed}: score ${total}/${checks.length * 4}, calls ${usage.length}, miss ${miss}, read ${read}, hit ${(read / (read + miss) * 100).toFixed(1)}%, last request ${lastChars} chars`);
save(out, JSON.stringify({ arm: label, model: model.id, seed, checks, mutations, usage: usage.map(r => ({ cold: r.cold, request: r.request, output: r.usage?.output })) }, null, 1));
