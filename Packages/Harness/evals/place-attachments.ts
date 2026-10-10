import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runTurn, type HarnessHost, type UsageRecord } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey, save } from './support.ts';

// Read the production prefix so this eval exercises the text the native app sends.
const source = readFileSync(new URL('../../LedgerKit/Sources/LedgerPersistence/MessageAttachments.swift', import.meta.url), 'utf8');
const prefix = source.match(/"(Attached places selected[^"\n]+)\\n"/)?.[1];
assert.ok(prefix, 'Missing native attachment context');
const places = [{ name: 'Synthetic Tokyo station', latitude: 35.681234, longitude: 139.767123 },
  { name: 'Synthetic Ueno park', latitude: 35.714812, longitude: 139.773045 }];
const reader: HarnessHost['reader'] = { ledgerFacts: async () => null, activeLedgers: async () => [], ledger: async () => null,
  profile: async () => null, conversation: async () => null, pendingReceiptIds: async () => [], receipt: async () => null,
  chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [] };
const rows: { id: string; text: string; attachments: unknown; reply: string; tools: string[]; pass: boolean;
  result: unknown; requests: unknown[]; usage: UsageRecord[] }[] = [];
const out = process.argv[2];
assert.ok(out, 'Supply a result JSON path');

async function turn(store: MemoryStore, id: string, text: string, attachments: typeof places,
  check: (reply: string, tools: string[]) => boolean) {
  const now = Date.now();
  store.begin(id, text, undefined, now);
  if (attachments.length) store.transcript.at(-1)!.message.content = [
    ...(text ? [{ type: 'text', text }] : []), { type: 'text', text: `<attachment>\n${prefix}\n${JSON.stringify({ places: attachments })}\n</attachment>` },
  ];
  const row: (typeof rows)[number] = { id, text, attachments, reply: '', tools: [], pass: false, result: null, requests: [], usage: [] };
  rows.push(row);
  const host: HarnessHost = { store, reader, usage: usage => { row.usage.push(usage); },
    emit: event => {
      if (event.type === 'segment') row.reply += event.text + '\n';
      if (event.type === 'tool_start') row.tools.push(event.name);
    },
    fetch: async (url, init) => {
      const response = await fetch(url, init);
      row.requests.push({ body: JSON.parse(String(init?.body)), raw: await response.clone().text() });
      return response;
    },
  };
  row.result = await runTurn(host, { runId: id, conversationId: store.conversationId,
    scope: { kind: 'home', ledgerId: null, defaultTargetId: null }, model, apiKey: requireKey(), recover: false,
    env: { now, actorId: 'A', locale: 'en-US', timeZone: 'Asia/Tokyo' } }).result;
  store.runs.get(id)!.status = 'complete';
  row.pass = (row.result as any).status === 'complete' && check(row.reply, row.tools);
  save(out, { date: new Date().toISOString(), model, rows });
  console.log(`${row.pass ? 'PASS' : 'FAIL'} ${id}: ${row.reply.trim()}`);
}

const noWrites = (tools: string[]) => !tools.some(tool => tool.startsWith('propose_') || tool === 'get_current_location');
const exact = (reply: string) => places.every(place => reply.includes(String(place.latitude)) && reply.includes(String(place.longitude)));
const retained = new MemoryStore('retained-places');
await turn(retained, 'exact-coordinates', 'For my Tokyo trip, list the two attached place names and their exact latitude and longitude. Do not search or save anything.', places,
  (reply, tools) => exact(reply) && noWrites(tools));
await turn(retained, 'next-turn', 'Repeat the exact coordinates of the park I attached in the previous message. Do not search.', [],
  (reply, tools) => reply.includes('35.714812') && reply.includes('139.773045') && noWrites(tools));
await turn(new MemoryStore('only-places'), 'only-places', '', places,
  (reply, tools) => /\?|what|would you|how can/i.test(reply) && noWrites(tools));
await turn(new MemoryStore('not-gps'), 'not-current-location', 'For travel planning: do these attachments prove I am currently in Tokyo? Answer briefly without searching.', places,
  (reply, tools) => /no|not|doesn.t|don.t|cannot|can.t/i.test(reply) && noWrites(tools));
await turn(new MemoryStore('not-route'), 'not-route', 'For my trip, does the order of the attached places specify the route I want? Answer briefly without searching.', places,
  (reply, tools) => /no|not|doesn.t|don.t/i.test(reply) && noWrites(tools));
await turn(new MemoryStore('duplicate-names'), 'same-name-distinct-coordinates', 'For my trip, list the exact coordinates of both attached places with the same name. Do not merge them or search.',
  places.map(place => ({ ...place, name: 'Synthetic same-name venue' })), (reply, tools) => exact(reply) && noWrites(tools));
assert.ok(rows.every(row => row.pass), `${rows.filter(row => !row.pass).map(row => row.id).join(', ')} failed`);
