import assert from 'node:assert/strict';
import { test } from 'node:test';

import type { ModelConfig } from '../src/configuration.ts';
import type { LedgerReader } from '../src/ports.ts';
import { toolDefinitions } from '../src/scenes/index.ts';
import type { CodeHost } from '../src/modes/code/repl.ts';
import { type HarnessHost, runTurn } from '../src/turn.ts';
import { analysisContext } from './support/analysisFacts.ts';
import { MemoryStore } from './support/memoryStore.ts';
import { quickjsCode } from './support/quickjsCode.ts';

const model: ModelConfig = {
  id: 'fixture', name: 'fixture', provider: 'openai', api: 'openai-completions', baseUrl: 'https://fixture.invalid/v1',
  reasoning: false, input: ['text'], contextWindow: 4096, maxTokens: 256, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
};

function sse(deltas: unknown[], finish = 'stop') {
  const chunks = [...deltas.map(delta => ({ delta, finish_reason: null })), { delta: {}, finish_reason: finish }];
  const text = chunks.map(choice => `data: ${JSON.stringify({ id: 'r', choices: [{ index: 0, ...choice }] })}\n\n`).join('') + 'data: [DONE]\n\n';
  return new Response(text, { headers: { 'content-type': 'text/event-stream' } });
}
type Step = { repl: string } | { poll: string };
/** The value after "Result: " in a repl or poll answer. */
const resultValue = (text: string) => { try { return JSON.parse(/^Result: (.*)$/m.exec(text)![1]); } catch { return undefined; } };

async function turn(steps: Step[], options: { code?: CodeHost | false; slowReads?: number; host?: Partial<HarnessHost>; location?: unknown;
  reader?: Partial<LedgerReader>; attachedFiles?: boolean } = {}) {
  const store = new MemoryStore('2');
  store.begin('R', 'How much did we spend?');
  const context = analysisContext();
  const base: LedgerReader = { ...context.reader, ...options.reader };
  const reader: LedgerReader = options.slowReads ? { ...base,
    ledgerFacts: async id => { await new Promise(resolve => setTimeout(resolve, options.slowReads)); return base.ledgerFacts(id); } } : base;
  const requests: any[] = [], events: any[] = [];
  const replies = steps.map((step, index) => {
    const [name, args] = 'repl' in step ? ['repl', { code: step.repl }] : ['poll', { id: step.poll }];
    return sse([{ tool_calls: [{ index: 0, id: `call-${index + 1}`, type: 'function', function: { name, arguments: JSON.stringify(args) } }] }], 'tool_calls');
  });
  const host: HarnessHost = {
    store, reader, emit: event => { events.push(event); },
    fetch: async (_url, init) => { requests.push(JSON.parse(String(init?.body))); return replies.shift() ?? sse([{ content: 'Done.' }]); },
    ...(options.code === false ? {} : { code: options.code ?? quickjsCode() }),
    ...options.host,
  };
  const result = await runTurn(host, { runId: 'R', conversationId: '2', scope: { kind: 'ledger', ledgerId: '1', defaultTargetId: null },
    model, apiKey: 'k', env: context.env, recover: false, ...(options.location ? { location: options.location as never } : {}),
    ...(options.attachedFiles ? { attachedFiles: true } : {}) }).result;
  const tools = store.transcript.filter(e => e.message.role === 'toolResult').map(e => e.message as any);
  return { store, result, tools, texts: tools.map(tool => tool.content?.[0]?.text as string), values: tools.map(tool => resultValue(tool.content?.[0]?.text ?? '')), requests, events };
}

// A 1,234-row sheet served the way the app's reader.readFile pages it.
function fileReader(calls: Record<string, unknown>[]): Partial<LedgerReader> {
  const rows = Array.from({ length: 1234 }, (_, index) => [`2026-09-${String(index % 28 + 1).padStart(2, '0')}`, `Item ${index}`, String(index * 10)]);
  return {
    readFile: async (runId, args) => {
      calls.push({ runId, ...args });
      if (args.file !== 'F1') return { error: `No file ${String(args.file)} in this chat.` };
      if (args.sheet !== undefined && args.sheet !== 'Sheet1') return { error: `No sheet "${String(args.sheet)}". Sheets: "Sheet1".` };
      const offset = Number(args.offset ?? 0), limit = Number(args.limit ?? 200), end = Math.min(rows.length, offset + limit);
      return { name: 'export.csv', sheet: 'Sheet1', sheets: [{ name: 'Sheet1', rows: rows.length }], total_rows: rows.length, offset,
        rows: rows.slice(offset, end), ...(end < rows.length ? { next_offset: end } : {}) };
    },
  };
}

test('a script pages through an attached file with read_file and sums it', async () => {
  const calls: Record<string, unknown>[] = [];
  const { values } = await turn([{ repl: `let offset = 0, count = 0, total = 0, page;
do {
  page = tools.read_file({ file: 'F1', offset, limit: 500 });
  for (const row of page.rows) { count++; total += Number(row[2]); }
  offset = page.next_offset;
} while (offset !== undefined);
return { count, total };` }], { reader: fileReader(calls), attachedFiles: true });
  assert.deepEqual(values[0], { count: 1234, total: 7_607_610 });
  assert.deepEqual(calls.map(call => [call.runId, call.offset]), [['R', 0], ['R', 500], ['R', 1000]]);
});

test('read_file mistakes reach the script as errors it can catch, without a host call for bad arguments', async () => {
  const calls: Record<string, unknown>[] = [];
  const { values } = await turn([{ repl: `const errors = [];
for (const args of [{ file: 'F9' }, { file: 'F1', sheet: 'Other' }, { file: 'F1', offset: 1.5 }, { offset: 0 }]) {
  try { tools.read_file(args); errors.push('ok'); } catch (error) { errors.push(error.message); }
}
return errors;` }], { reader: fileReader(calls), attachedFiles: true });
  const messages = (values[0] as string[]).map(text => { try { return JSON.parse(text).message; } catch { return text; } });
  assert.match(messages[0], /No file F9 in this chat/);
  assert.match(messages[1], /No sheet "Other"/);
  assert.match(messages[2], /offset must be an integer|offset/);
  assert.match(messages[3], /file/);
  assert.equal(calls.length, 2, 'only well-formed calls reach the app');
});

test('scripts in a chat with an attached file get the file limits', async () => {
  for (const [attachedFiles, cpuMs, hostCalls] of [[false, 2000, 50], [true, 10_000, 200]] as const) {
    const seen: { cpuMs: number; hostCalls: number }[] = [];
    const code: CodeHost = {
      run: async request => { seen.push(request.limits); return { status: 'ok', output: JSON.stringify({ ok: true, value: 1, logs: [] }) }; },
      close: () => {},
    };
    await turn([{ repl: 'return 1;' }], { code, attachedFiles });
    assert.deepEqual(seen.map(({ cpuMs: cpu, hostCalls: calls }) => [cpu, calls]), [[cpuMs, hostCalls]], String(attachedFiles));
  }
});

test('home, ledger and trip chats offer only repl and poll; reads and proposals are typed functions; group keeps its tools', () => {
  for (const kind of ['home', 'ledger', 'trip'] as const) assert.deepEqual(toolDefinitions(kind).map(tool => tool.name), ['repl', 'poll'], kind);
  const group = toolDefinitions('group').map(tool => tool.name);
  for (const kept of ['query_expenses', 'propose_expense']) assert.ok(group.includes(kept), kept);
  assert.ok(!group.includes('repl'));
  const description = toolDefinitions('trip').find(tool => tool.name === 'repl')!.description;
  assert.match(description, /declare const tools: \{\n/);
  assert.doesNotMatch(description, /\bcalculate\(|tools\.calculate/, 'scripts compute in JavaScript');
  assert.match(description, /\n\s+refs: number\[\]; \/\/ [^\n]*\(minItems: 2, maxItems: 5\)/, 'numeric bounds are part of the declaration');
  assert.match(description, /\n  read_expenses\(args\?: \{/);
  assert.doesNotMatch(description, /\n  (query_expenses|get_expense)\(/);
  assert.match(description, /\n  propose_expense\(args: \{\n[\s\S]*?\n  \}\): Proposal;/);
  assert.match(description, /\ntype Proposal = \{ proposalId: string; status: 'pending_confirmation' \};/);
  assert.match(description, /\ntype Treat = \{/, 'a named type another one uses is declared too');
  const readOnly = toolDefinitions('trip', true, true).find(tool => tool.name === 'repl')!.description;
  // A completed ledger can still export or be reopened; every other proposal is gone.
  assert.doesNotMatch(readOnly, /propose_(?!action\b)/);
  assert.match(readOnly, /\n  propose_action\(/);
});

test('each repl call is a fresh function body: return sends the value back, await works, and nothing carries over', async () => {
  const { result, tools, values, texts, events } = await turn([
    { repl: `const s = tools.read_expenses();\nconst a = await Promise.resolve(1);\nconsole.log('matched', s.expenses.length);\nreturn s.expenses.length + a` },
    { repl: 'return typeof s' },
  ]);
  assert.deepEqual(result, { status: 'complete' });
  assert.deepEqual(tools.map(tool => [tool.toolName, tool.isError]), [['repl', false], ['repl', false]]);
  assert.deepEqual(values, [4, 'undefined']);
  assert.match(texts[0], /^Script completed\nResult: 4\nLogs:\nmatched 3$/);
  assert.deepEqual(events.filter(e => e.type === 'tool_start').map(e => e.name), ['repl', 'read_expenses', 'repl']);
});

test('a script that failed leaves no declarations behind, so the next one can reuse the names', async () => {
  const { tools, texts, values } = await turn([
    { repl: `const r = tools.read_expenses({ from_date: 'soon' });\nreturn r.expenses.length` },
    { repl: `const r = tools.read_expenses();\nreturn r.expenses.length` },
  ]);
  assert.deepEqual(tools.map(tool => tool.isError), [true, false]);
  assert.match(texts[0], /^Script failed\nError: Error: /);
  assert.equal(values[1], 3);
});

test('a script that returns nothing says how to send a value back, and an uncaught error is a failure with its name', async () => {
  const { tools, texts } = await turn([{ repl: 'const a = 1;\na + 1' }, { repl: 'throw new TypeError("boom")' }]);
  assert.deepEqual(tools.map(tool => tool.isError), [false, true]);
  assert.match(texts[0], /^Script completed\n.*return/);
  assert.match(texts[1], /^Script failed\nError: TypeError: boom/);
});

test('a failing call throws inside the script, where it can be caught', async () => {
  const { tools, values } = await turn([{ repl: `let r;\ntry { tools.read_expenses({ from_date: 'soon' }); } catch (error) { r = 'caught: ' + error.message; }\nreturn r` }]);
  assert.equal(tools[0].isError, false);
  assert.match(values[0], /^caught: .*from_date/);
});

test('a runaway script is stopped at the time limit, and a script that never settles is an error', async () => {
  const { tools, texts } = await turn([{ repl: 'while (true) {}' }, { repl: 'await new Promise(() => {})' }]);
  assert.deepEqual(tools.map(tool => tool.isError), [true, true]);
  assert.match(texts[0], /time limit/);
  assert.match(texts[1], /did not finish/);
});

test('a large result is cut with a marker', async () => {
  const { tools, texts } = await turn([{ repl: `return 'x'.repeat(100000)` }]);
  assert.equal(tools[0].isError, false);
  assert.ok(texts[0].length < 20_000);
  assert.match(texts[0], /\[truncated \d+ characters\]/);
});

test('model code cannot reach the network or the host bridge', async () => {
  const { values } = await turn([{ repl: `return ['fetch', 'host', 'require', 'process', 'setTimeout', 'query_expenses', 'queryExpenses'].map(k => typeof globalThis[k]).join(',') + ',' + typeof host` }]);
  assert.equal(values[0], 'undefined,undefined,undefined,undefined,undefined,undefined,undefined,undefined');
});

test('a slow script answers running, refuses a second repl, and poll returns its result', async () => {
  const code = quickjsCode({ waitMs: 50, pollMs: 5000 });
  const { tools, texts, values } = await turn([{ repl: `return tools.read_expenses().expenses.length` }, { repl: 'return 1' }, { poll: '1' }], { code, slowReads: 400 });
  assert.deepEqual(tools.map(tool => [tool.toolName, tool.isError]), [['repl', false], ['repl', true], ['poll', false]]);
  assert.match(texts[0], /^Script running with id 1\. Call poll with id 1\.$/);
  assert.match(texts[1], /still running/);
  assert.equal(values[2], 3);
});

test('the session closes when the turn ends', async () => {
  const inner = quickjsCode();
  const closed: string[] = [];
  const code: CodeHost = { run: (...args) => inner.run(...args), close: session => { closed.push(session); inner.close(session); } };
  await turn([{ repl: 'return 1' }], { code });
  assert.deepEqual(closed, ['R']);
});

test('one script can create several proposal cards, in call order', async () => {
  const { tools, values, store } = await turn([{ repl: `const a = tools.propose_expense({ merchant: 'Lunch', amount: '30', currency: 'CNY', payer: 'Alice' });
const b = tools.propose_expense({ merchant: 'Taxi', amount: '12', currency: 'CNY', payer: 'Bob' });
return [a, b]` }]);
  assert.equal(tools[0].isError, false, JSON.stringify(tools[0]));
  assert.deepEqual(values[0], [{ proposalId: '1', status: 'pending_confirmation' }, { proposalId: '2', status: 'pending_confirmation' }]);
  assert.deepEqual(store.cards.map(card => JSON.parse(card.payload ?? '{}').merchant), ['Lunch', 'Taxi']);
});

test('a script draws its proposal while it is written, then each card again with its full arguments just before it is created', async () => {
  const { events } = await turn([{ repl: `const amount = String(10 * 3);
tools.propose_expense({ merchant: 'Lunch', amount: '30', currency: 'CNY', payer: 'Alice' });
tools.propose_expense({ merchant: 'Taxi', amount, currency: 'CNY', payer: 'Bob' });` }]);
  const drafts = events.filter(e => e.type === 'tool_draft' && e.arguments);
  assert.deepEqual(drafts.map(e => [e.name, e.toolCallId, e.arguments.merchant, e.arguments.amount]), [
    ['propose_expense', 'call-1', 'Lunch', '30'],
    ['propose_expense', 'call-1:1', 'Lunch', '30'],
    ['propose_expense', 'call-1:2', 'Taxi', '30'],
  ]);
  const order = events.map(e => `${e.type}:${e.toolCallId ?? ''}`);
  assert.ok(order.indexOf('tool_draft:call-1:1') < order.indexOf('tool_start:call-1:2'), order.join(' '));
});

test('each call a script makes ends with the step it started, failed calls marked, so the chat can tick steps off', async () => {
  const { events } = await turn([{ repl: `const rows = tools.read_expenses({});
try { tools.propose_expense({ merchant: 'Lunch', amount: '30', currency: 'CNY', payer: 'Nobody' }); } catch {}
return rows.length` }]);
  const inner = events.filter(e => (e.type === 'tool_start' || e.type === 'tool_end') && /:/.test(e.toolCallId));
  assert.deepEqual(inner.map(e => [e.type, e.toolCallId, e.isError]), [
    ['tool_start', 'call-1:1', undefined], ['tool_end', 'call-1:1', false],
    ['tool_start', 'call-1:2', undefined], ['tool_end', 'call-1:2', true],
  ]);
  const read = inner[1];
  assert.equal(read.messageId, inner[0].messageId);
  assert.equal(typeof read.result.details.count, 'number');
  assert.match(inner[3].result.content[0].text, /.+/);
});

test('an invalid proposal throws inside the script and creates no card', async () => {
  const { tools, values, store } = await turn([{ repl: `let r;
try { tools.propose_expense({ merchant: 'Lunch', amount: '30', currency: 'CNY', payer: 'Nobody' }); } catch (error) { r = 'caught: ' + error.message; }
try { tools.propose_expense({ merchant: 'Lunch' }); } catch (error) { r += ' | ' + error.message; }
return r` }]);
  assert.equal(tools[0].isError, false);
  assert.match(values[0], /^caught: .+ \| .+/);
  assert.doesNotMatch(values[0], /not defined/);
  assert.equal(store.cards.length, 0);
});

function assistantCall(id: string, name: string, args: unknown) {
  return JSON.stringify({ role: 'assistant', stopReason: 'toolUse', api: 'openai-completions', provider: 'openai', model: 'fixture', timestamp: 1,
    content: [{ type: 'toolCall', id, name, arguments: args }] });
}
const lunch = { merchant: 'Lunch', amount: '30', currency: 'CNY', payer: 'Alice' };

async function recover(name: string, args: unknown, before?: (store: InstanceType<typeof MemoryStore>) => Promise<void>) {
  const store = new MemoryStore('2');
  store.begin('R1', 'Record lunch and taxi', 'U1');
  await store.checkpoint('2', 'R1', 'R1:1', assistantCall('call-1', name, args));
  await before?.(store);
  store.runs.get('R1')!.status = 'interrupted';
  store.runs.set('R2', { id: 'R2', userMessageId: 'U1', status: 'running', createdAt: 1 });
  const context = analysisContext();
  const result = await runTurn({ store, reader: context.reader, emit: () => {}, fetch: async () => sse([{ content: 'Done.' }]), code: quickjsCode() },
    { runId: 'R2', conversationId: '2', scope: { kind: 'ledger', ledgerId: '1', defaultTargetId: null }, model, apiKey: 'k', env: context.env, recover: true }).result;
  const tool = store.transcript.find(e => e.message.role === 'toolResult')!.message as any;
  return { store, result, tool, text: tool.content[0].text as string };
}

test('recovery reruns a pending repl under the resumed run and keeps the cards it made before the kill', async () => {
  const code = `const a = tools.propose_expense(${JSON.stringify(lunch)});
const b = tools.propose_expense({ merchant: 'Taxi', amount: '12', currency: 'CNY', payer: 'Bob' });
return [a.proposalId, b.proposalId]`;
  const { store, result, tool, text } = await recover('repl', { code }, store => store.commitInnerCall({ conversationId: '2', runId: 'R1',
    assistantMessageId: 'R1:1', toolCallId: 'call-1', innerId: 'call-1:1', name: 'propose_expense', arguments: JSON.stringify(lunch),
    outcome: { kind: 'proposal', targetLedgerId: null } }).then(() => {}));
  assert.deepEqual(result, { status: 'complete' });
  assert.equal(tool.isError, false, text);
  assert.deepEqual(resultValue(text), ['1', '2']);
  assert.deepEqual(store.cards.map(card => JSON.parse(card.payload ?? '{}').merchant), ['Lunch', 'Taxi']);
});

test('after an interruption a failing repl and a lost poll say so, so the model does not redo cards', async () => {
  const failed = await recover('repl', { code: 'return earlier.total' });
  assert.equal(failed.tool.isError, true);
  assert.match(failed.text, /interrupted[\s\S]*already in the chat[\s\S]*ReferenceError/);
  const lost = await recover('poll', { id: '1' });
  assert.equal(lost.tool.isError, true);
  assert.match(lost.text, /interrupted[\s\S]*already in the chat/);
});

test('a host without a code engine runs the same chat with the classic tools', async () => {
  const { result, requests } = await turn([], { code: false });
  assert.equal(result.status, 'complete');
  const names = requests[0].tools.map((tool: any) => tool.function.name);
  assert.ok(!names.includes('repl') && names.includes('query_expenses') && names.includes('propose_expense'), names.join(','));
});
async function runIn(store: MemoryStore, runId: string, text: string, code: CodeHost | undefined, replies: Response[] = []) {
  for (const run of store.runs.values()) run.status = 'complete';
  store.begin(runId, text);
  const context = analysisContext();
  const requests: any[] = [];
  const host: HarnessHost = { store, reader: context.reader, emit: () => {}, ...(code ? { code } : {}),
    fetch: async (_url, init) => { requests.push(JSON.parse(String(init?.body))); return replies.shift() ?? sse([{ content: 'Same as before.' }]); } };
  const result = await runTurn(host, { runId, conversationId: '2', scope: { kind: 'ledger', ledgerId: '1', defaultTargetId: null },
    model, apiKey: 'k', env: context.env, recover: false }).result;
  const last = requests.at(-1);
  const calls = last.messages.flatMap((message: any) => message.tool_calls ?? []).map((call: any) => call.function.name);
  return { result, tools: last.tools.map((tool: any) => tool.function.name), calls };
}

const callTool = (name: string, args: unknown) =>
  sse([{ tool_calls: [{ index: 0, id: `call-${name}`, type: 'function', function: { name, arguments: JSON.stringify(args) } }] }], 'tool_calls');

test('switching to classic mid-conversation sends the earlier repl call as it was, beside the classic tools', async () => {
  const first = await turn([{ repl: 'return tools.read_expenses().expenses.length' }]);
  const next = await runIn(first.store, 'R2', 'And per person?', undefined);
  assert.deepEqual(next.result, { status: 'complete' });
  assert.ok(next.tools.includes('query_expenses') && !next.tools.includes('repl'));
  assert.ok(next.calls.includes('repl'));
});

test('switching to code mode mid-conversation sends the earlier classic call as it was, beside repl and poll', async () => {
  const store = new MemoryStore('2');
  const classic = await runIn(store, 'R1', 'Total?', undefined, [callTool('query_expenses', { view: 'summary' })]);
  assert.deepEqual(classic.result, { status: 'complete' });
  const code = await runIn(store, 'R2', 'And now?', quickjsCode());
  assert.deepEqual(code.result, { status: 'complete' });
  assert.deepEqual(code.tools, ['repl', 'poll']);
  assert.ok(code.calls.includes('query_expenses'));
});

// Functions a chat needs rarely are one line in the prompt; a script reads the rest, with no host call.
test('tools.describe gives a rarely used function its whole declaration and notes', async () => {
  const description = toolDefinitions('ledger').find(tool => tool.name === 'repl')!.description;
  assert.match(description, /\n  search_chat_history\(args: Record<string, unknown>\): unknown;/);
  assert.doesNotMatch(description, /For earlier details that are missing/);
  const { values, texts, events } = await turn([
    { repl: "return tools.describe('search_chat_history')" },
    { repl: "return tools.describe('drop_tables')" },
  ]);
  assert.match(values[0], /^\/\*\* Find original messages[\s\S]*\n   \* For earlier details that are missing/);
  assert.match(values[0], /\n  search_chat_history\(args: \{\n\s+scope\?: 'current' \| 'origin';/);
  assert.match(texts[1], /No function named drop_tables\./);
  assert.deepEqual(events.filter(e => e.type === 'tool_start').map(e => e.name), ['repl', 'repl']);
});

// An expense update and a booking payment take propose_expense's fields: declared as its argument type less what the check refuses.
test('fields that take propose_expense fields are declared from its argument type', () => {
  const description = toolDefinitions('trip').find(tool => tool.name === 'repl')!.description;
  assert.match(description, /\n\s+expense\?: Omit<Parameters<typeof tools\.propose_expense>\[0\], 'place' \| 'plan' \| 'plan_date'>; \/\/ Only for update/);
});

// A field checked against another tool's schema is declared with that schema, not the other tool's arguments: a trip booking's
// payment takes no plan or plan_date, though the trip's propose_expense does.
test('a booking payment is declared with exactly the fields its check accepts', async () => {
  const repl = (await import('../src/scenes/index.ts')).chatTools('trip').find(tool => tool.definition.name === 'repl')!;
  const { declarations } = await import('../src/modes/code/declarations.ts');
  const booking = declarations(repl.functions!).described.propose_booking;
  assert.match(booking, /\n    payment\?: Omit<Parameters<typeof tools\.propose_expense>\[0\], 'plan' \| 'plan_date'>; \/\/ Amount already charged/);
});

// A card a script made before it failed is already in the chat; the error says so, or a retry makes it twice.
test('a script that fails after creating a card says which cards exist', async () => {
  const { texts, store } = await turn([{ repl: `tools.propose_expense({ merchant: 'Taxi', amount: '12', currency: 'CNY', payer: 'Bob' });
throw new Error('oops')` }]);
  assert.equal(store.cards.length, 1);
  assert.match(texts[0], /^Script failed\nError: Error: oops/);
  assert.match(texts[0], new RegExp(`already in the chat: propose_expense \\(proposal ${store.cards[0].id}\\)\\. Do not create them again`));
});

// The one nearby search of a message must not be lost to a later throw: its card and expiry stay with the failed result.
test('a nearby search in a script that then fails keeps its card', async () => {
  const now = Date.now();
  const { texts, store } = await turn([{ repl: "tools.search_nearby_places({ query: 'cafe', need: 'lookup' });\nthrow new Error('oops')" }], {
    location: { status: 'available', latitude: 35.0037, longitude: 135.7788, accuracyM: 20, capturedAt: now },
    host: { searchNearby: async () => ({ status: 'ok', backend: 'mapkit', fetchedAt: now,
      candidates: [{ placeId: 'A', name: 'Komori', latitude: 35.004, longitude: 135.779 }] }) as never },
  });
  assert.match(texts[0], /^Script failed/);
  const commit = store.ops.find((op: any) => op.op === 'commitToolExecution' && op.commit.name === 'repl') as any;
  assert.ok(commit?.commit.outcome.card, JSON.stringify(commit?.commit.outcome));
  assert.match(JSON.parse(commit.commit.outcome.card).places?.[0]?.name ?? '', /Komori/);
});
