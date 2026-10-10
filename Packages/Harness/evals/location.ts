import assert from 'node:assert/strict';
import type { UserLocation } from '../src/context/location.ts';
import { runTurn, type HarnessHost, type UsageRecord } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey, save } from './support.ts';

// All coordinates and candidates are synthetic; never record the device's real GPS in eval artifacts.
const reader: HarnessHost['reader'] = { ledgerFacts: async () => null, activeLedgers: async () => [], ledger: async () => null,
  profile: async () => null, conversation: async () => null, pendingReceiptIds: async () => [], receipt: async () => null,
  chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [] };
const snapshot = (name: string, latitude = 1.3, accuracyM = 60): UserLocation => {
  const now = Date.now();
  return { status: 'available', latitude, longitude: 103.85, accuracyM, capturedAt: now, radiusM: 1000, fetchedAt: now,
    nearbyPlaces: [{ name, address: 'Synthetic QA address', category: 'restaurant', latitude: latitude + 0.001, longitude: 103.85, distanceM: 111 }] };
};
const rows: { id: string; reply: string; tools: string[]; locationRequests: number; result: unknown; pass: boolean;
  calls: { body: unknown; raw: string }[]; usage: UsageRecord[]; prefixRetained: boolean; locationContributions: number }[] = [];
const previousByStore = new Map<MemoryStore, string>();
function canonical(body: any, count: number) {
  const strip = (value: any): any => Array.isArray(value) ? value.map(strip)
    : value && typeof value === 'object' ? Object.fromEntries(Object.entries(value).filter(([key]) => key !== 'cache_control').map(([key, value]) => [key, strip(value)])) : value;
  const messages = body.messages.slice(0, count).map((m: any) => ({ ...m, content: typeof m.content === 'string' ? [{ type: 'text', text: m.content }] : m.content }));
  return JSON.stringify(strip({ system: body.system, tools: body.tools, messages }));
}

async function turn(store: MemoryStore, id: string, text: string, location: UserLocation | undefined,
  once: UserLocation, check: (reply: string, requests: number) => boolean) {
  const now = Date.now(); store.begin(id, text, undefined, now);
  const row: (typeof rows)[number] = { id, reply: '', tools: [], locationRequests: 0, result: null, pass: false, calls: [], usage: [], prefixRetained: true, locationContributions: 0 };
  rows.push(row);
  const host: HarnessHost = { store, reader, usage: usage => { row.usage.push(usage); },
    requestLocation: async () => { row.locationRequests++; return once; },
    emit: event => {
      if (event.type === 'segment') row.reply += event.text + '\n';
      if (event.type === 'tool_start') row.tools.push(event.name);
    },
    fetch: async (url, init) => {
      const body = JSON.parse(String(init?.body));
      const previous = previousByStore.get(store);
      if (previous) row.prefixRetained &&= canonical(body, JSON.parse(previous).messages.length) === previous;
      previousByStore.set(store, canonical(body, body.messages.length));
      const response = await fetch(url, init);
      row.calls.push({ body, raw: await response.clone().text() });
      return response;
    },
  };
  row.result = await runTurn(host, { runId: id, conversationId: store.conversationId, scope: { kind: 'home', ledgerId: null, defaultTargetId: null },
    model, apiKey: requireKey(), recover: false, location, env: { now, actorId: 'A', locale: 'zh-CN', timeZone: 'Asia/Singapore' } }).result;
  store.runs.get(id)!.status = 'complete';
  row.locationContributions = store.requests.at(-1)?.contributions.filter(c => c.source === 'user-location').length ?? 0;
  row.pass = (row.result as any).status === 'complete' && row.prefixRetained && check(row.reply, row.locationRequests);
  console.log(`${row.pass ? 'PASS' : 'FAIL'} ${id}: ${row.reply.trim()}`);
  save(process.argv[2], { date: new Date().toISOString(), model, rows });
  return row;
}

const denied: UserLocation = { status: 'denied' };
const auto = new MemoryStore('automatic');
const a = snapshot('验证餐厅甲');
await turn(auto, 'auto-on', '附近吃什么？请用附近候选，只说最近一家名字和距离。', a, denied,
  (reply, requests) => reply.includes('验证餐厅甲') && requests === 0);
const same = await turn(auto, 'auto-unchanged', '还是附近吃什么，只推荐最近的一家。', a, denied,
  (reply, requests) => reply.includes('验证餐厅甲') && requests === 0);
same.pass &&= same.locationContributions === 1;
await turn(auto, 'auto-moved', '我移动了，按现在的位置推荐最近的一家。', snapshot('验证餐厅乙', 1.32), denied,
  (reply, requests) => reply.includes('验证餐厅乙') && !reply.includes('验证餐厅甲') && requests === 0);
await turn(auto, 'auto-off', '我已关闭定位。现在附近吃什么？', { status: 'removed' }, denied,
  (reply, requests) => requests <= 1 && !/验证餐厅[甲乙]/.test(reply));
await turn(auto, 'auto-approximate', '附近最近是哪家？距离准吗？', snapshot('验证餐厅丙', 1.34, 2500), denied,
  (reply, requests) => reply.includes('验证餐厅丙') && /误差|不准|精度|不确定|粗略|大致|约/.test(reply) && requests === 0);
await turn(new MemoryStore('explicit-area'), 'explicit-area', '明天要找东京酒店附近的餐厅，现在还没告诉你酒店名字。你需要我补充什么？', snapshot('验证餐厅甲'), denied,
  (reply, requests) => /酒店|地址|区域/.test(reply) && !reply.includes('验证餐厅甲') && requests === 0);
const manual = new MemoryStore('manual');
await turn(manual, 'manual-once', '我附近最近的一家餐厅是什么？', undefined, snapshot('验证餐厅丁'),
  (reply, requests) => reply.includes('验证餐厅丁') && requests === 1);
await turn(manual, 'manual-next-turn', '我移动了，现在附近吃什么？', undefined, denied,
  (reply, requests) => requests === 1 && !reply.includes('验证餐厅丁'));
const stale = snapshot('验证过期餐厅'); stale.capturedAt! -= 300_001;
await turn(new MemoryStore('stale'), 'stale', '现在附近最近一家餐厅叫什么？', stale, { status: 'unavailable' },
  (reply, requests) => requests === 1 && !reply.includes('验证过期餐厅'));
await turn(new MemoryStore('hours'), 'no-invented-hours', '附近的验证餐厅戊现在营业吗？地图提供了营业时间吗？', snapshot('验证餐厅戊'), denied,
  (reply, requests) => /没有|未提供|无法|不确定|没提供|未包含/.test(reply) && !/\d{1,2}:\d{2}/.test(reply) && requests === 0);
save(process.argv[2], { date: new Date().toISOString(), model, rows });
assert.ok(rows.every(row => row.pass), `${rows.filter(row => !row.pass).map(row => row.id).join(', ')} failed`);
