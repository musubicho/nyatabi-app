import assert from 'node:assert/strict';
import { after, test } from 'node:test';

import type { ModelConfig } from '../src/configuration.ts';
import type { LedgerReader } from '../src/ports.ts';
import { type HarnessHost, runTurn } from '../src/turn.ts';
import { sceneDraft } from '../src/agent/draft.ts';
import { cardSession } from '../src/cards/runtime.ts';
import { showCardTool } from '../src/tools/showCard.ts';
import { CARD_KIND, cardSummary } from '../src/ledger/context.ts';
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

const quickjs = quickjsCode();
const sessions = new Set<string>();
const code = { ...quickjs, run: (...args: Parameters<typeof quickjs.run>) => { sessions.add(args[0].session); return quickjs.run(...args); } };
after(() => { for (const session of sessions) quickjs.close(session); });

async function turn(scripts: string[], options: { reader?: Partial<LedgerReader>; scope?: 'ledger' | 'home' } = {}) {
  const store = new MemoryStore('2');
  store.begin('R', 'Can tracking use less battery on the trip?');
  const context = analysisContext();
  const home = options.scope === 'home';
  const reader: LedgerReader = { ...context.reader, appSettings: async () => ({ 'footprint.tripDefault': 'fine', 'footprint.pauseWhenStill': true }),
    // The card's scope comes from the conversation row, as in the app.
    ...(home ? { conversation: async (id: string) => ({ ...(await context.reader.conversation(id)), scope: 'home', ledgerId: null }) } : {}),
    ...options.reader };
  const requests: any[] = [];
  const replies = scripts.map((script, index) =>
    sse([{ tool_calls: [{ index: 0, id: `call-${index + 1}`, type: 'function', function: { name: 'repl', arguments: JSON.stringify({ code: script }) } }] }], 'tool_calls'));
  const host: HarnessHost = {
    store, reader, emit: () => {}, code,
    fetch: async (_url, init) => { requests.push(JSON.parse(String(init?.body))); return replies.shift() ?? sse([{ content: 'Done.' }]); },
  };
  const scope = options.scope === 'home' ? { kind: 'home' as const, ledgerId: null, defaultTargetId: null } : { kind: 'ledger' as const, ledgerId: '1', defaultTargetId: null };
  const result = await runTurn(host, { runId: 'R', conversationId: '2', scope, model, apiKey: 'k', env: context.env, recover: false }).result;
  const texts = store.transcript.filter(e => e.message.role === 'toolResult').map(e => (e.message as any).content?.[0]?.text as string);
  return { store, result, texts, requests };
}

const settingsCard = `const card = tools.show_card({
  icon: "battery", eyebrow: "Settings", title: "Trip battery",
  data: { tip: "Saver is enough on foot." },
  source: \`export default function Body({ data }) {
    const detail = useSetting("footprint.tripDefault");
    return (<>
      <Section title="Footprint">
        <Setting id="footprint.tripDefault" note="Fine uses more battery" />
        {detail === "fine" && <Setting id="footprint.autoFine" />}
      </Section>
      <Note>{data.tip}</Note>
      <Footer><OpenScreen screen="settings.footprint" /><Submit label="Done" /></Footer>
    </>);
  }\`,
});
return card;`;

test('a script shows a card: rendered once in QuickJS with the current settings, checked, stored with its tree, and it ends the reply', async () => {
  const { store, texts, requests } = await turn([settingsCard]);
  assert.match(texts[0], /Result: \{"proposalId":"[^"]+","status":"pending_confirmation"\}/);
  const card = store.cards.find(entry => entry.kind === 'uiCard');
  assert.ok(card, 'the card is stored');
  const payload = JSON.parse(card!.payload!) as { v: number; head: Record<string, string>; program: string; data: unknown; tree: any[]; hooks: unknown; compact: boolean };
  assert.equal(payload.v, 1);
  assert.deepEqual(payload.head, { icon: 'battery', eyebrow: 'Settings', title: 'Trip battery' });
  assert.match(payload.program, /^\(function \(h, Fragment/);
  assert.deepEqual(payload.data, { tip: 'Saver is enough on foot.' });
  const types = JSON.stringify(payload.tree);
  assert.match(types, /"id":"footprint\.autoFine"/, 'useSetting saw tripDefault = fine');
  assert.equal(payload.compact, false);
  assert.equal(requests.length, 1, 'the card ends the reply: no second model call');
});

test('a card with only an OpenScreen is stored as a compact navigation card', async () => {
  const { store } = await turn([`return tools.show_card({ source: 'export default function Body() { return <OpenScreen screen="settings.footprint" />; }' });`]);
  const payload = JSON.parse(store.cards.find(entry => entry.kind === 'uiCard')!.payload!);
  assert.equal(payload.compact, true);
});

test('a card that does not compile, throws, or breaks a rule fails the call with what to fix, and nothing is stored', async () => {
  const attempts = [
    ['export default function Body() { return <Section> }', /TSX error/],
    ['export default function Body() { return <Text>{missing.x}</Text>; }', /missing/],
    ['export default function Body() { return <Setting id="ai.enabled" />; }', /ai\.enabled.*OpenScreen/],
    ['export default function Body() { return <Row label="a" colour="red" />; }', /colour/],
  ] as const;
  for (const [source, pattern] of attempts) {
    const { store, texts } = await turn([`try { tools.show_card({ source: ${JSON.stringify(source)} }); return "stored"; } catch (error) { return error.message; }`]);
    assert.match(texts[0], pattern, source);
    assert.equal(store.cards.length, 0, source);
  }
});

test('data over 64 KB and a ledger setting in the home chat are refused', async () => {
  const big = `try { tools.show_card({ data: { rows: "x".repeat(70000) }, source: 'export default function Body() { return <Text>hi</Text>; }' }); } catch (error) { return error.message; }`;
  assert.match((await turn([big])).texts[0], /64 KB/);
  const ledgerSetting = `try { tools.show_card({ source: 'export default function Body() { return <Setting id="ledger.trackDetail" />; }' }); } catch (error) { return error.message; }`;
  assert.match((await turn([ledgerSetting], { scope: 'home' })).texts[0], /ledger chat/);
});

test('the repl prompt declares show_card whole, describe adds its components, and scripts can be longer', async () => {
  const { requests, texts } = await turn([`return tools.describe("show_card")`]);
  const repl = requests[0].tools.find((tool: any) => tool.function.name === 'repl').function;
  assert.match(repl.description, /\n  show_card\(args: \{/);
  assert.match(repl.description, /describe\(name: 'show_card'/);
  assert.doesNotMatch(repl.description, /declare function Setting\(/);
  assert.match(texts[0], /show_card\(args: \{/);
  assert.match(texts[0], /declare function Setting\(/);
  assert.match(texts[0], /ends your reply/);
  assert.equal(repl.parameters.properties.code.maxLength, 14000);
});

test('a half-written card draws as a compiled program; the draft renders with placeholders where data has not been read', async () => {
  const partial = { icon: 'battery', title: 'Trip battery', source: 'export default function Body({ data }) {\n  return (<>\n    <Stats items={[{ value: data.today, label: "Today" }]} />\n    <Section title="Footprint">\n      <Text>{data.count} stops so far</Text>\n      <Setting id="footprint.tri' };
  const draft = sceneDraft([showCardTool], 'show_card', partial);
  assert.ok(draft);
  const args = draft!.arguments as { head: Record<string, string>; program: string };
  assert.deepEqual(args.head, { icon: 'battery', title: 'Trip battery' });
  const { tree } = await cardSession(code, 'draft-1', args.program, new AbortController().signal).render({ draft: true });
  const json = JSON.stringify(tree);
  assert.match(json, /"type":"Section"/);
  assert.match(json, /"type":"#placeholder"/, 'data.count renders as a placeholder');
  assert.doesNotMatch(json, /"type":"Setting"/, 'the cut tag is not drawn');
  assert.equal(sceneDraft([showCardTool], 'show_card', { title: 'x', source: 'export default fun' }), null, 'nothing to draw before the JSX');
});

test('<cards> tells the model what the user changed on a card and what they submitted, not its program', () => {
  assert.equal(CARD_KIND.uiCard, 'card');
  const payload = JSON.stringify({ head: { title: 'Trip battery' }, program: '(function () {})', tree: [],
    changes: [{ id: 'footprint.tripDefault', from: 'fine', to: 'saver' }, { id: 'liveActivity.liveDistance', from: 'true', to: 'false' }],
    submitted: { values: { worry: 'rain' }, summary: 'rain' } });
  assert.equal(cardSummary('uiCard', payload),
    'Trip battery; the user changed footprint.tripDefault from fine to saver, liveActivity.liveDistance from true to false; submitted {"worry":"rain"}');
  assert.equal(cardSummary('uiCard', JSON.stringify({ head: {}, program: 'x' })), null);
});

test('useSetting with an id the catalog does not have, or a ledger setting in the home chat, is refused before the card is stored', async () => {
  const card = (id: string) => `return tools.show_card({ title: "x", source: \`export default function Body() { const v = useSetting("${id}"); return <Text>{String(v)}</Text>; }\` })`;
  const typo = await turn([card('footprint.tripDefalt')]);
  assert.match(typo.texts[0], /useSetting\("footprint\.tripDefalt"\): not a setting in <app_catalog>/);
  const home = await turn([card('ledger.name')], { scope: 'home' });
  assert.match(home.texts[0], /useSetting\("ledger\.name"\): .*belongs to a ledger/);
  const ok = await turn([card('footprint.tripDefault')]);
  assert.doesNotMatch(ok.texts[0], /useSetting/);
});
