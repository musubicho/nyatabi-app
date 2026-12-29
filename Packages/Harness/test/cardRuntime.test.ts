import assert from 'node:assert/strict';
import test, { after } from 'node:test';
import { compileCard } from '../src/cards/compile.ts';
import { CARD_RUNTIME, type CardNode, CardRuntimeError, cardSession } from '../src/cards/runtime.ts';
import { validateCardTree } from '../src/cards/validate.ts';
import { quickjsCode } from './support/quickjsCode.ts';

const quickjs = quickjsCode();
const opened = new Set<string>();
// Every session a test opens is closed at the end, so the QuickJS workers let the process exit.
const code = { ...quickjs, run: (...args: Parameters<typeof quickjs.run>) => { opened.add(args[0].session); return quickjs.run(...args); } };
after(() => { for (const session of opened) quickjs.close(session); });
let sessions = 0;
const open = (source: string, options: { data?: unknown; settings?: Record<string, unknown>; hooks?: unknown } = {}) =>
  cardSession(code, `card-test-${++sessions}`, compileCard(source), new AbortController().signal).render(options);

const find = (nodes: CardNode[], type: string): CardNode | undefined => {
  for (const node of nodes) {
    if (node.type === type) return node;
    const inner = find(node.children, type);
    if (inner) return inner;
  }
  return undefined;
};
const text = (nodes: CardNode[]): string => nodes.map(node => node.type === '#text' ? String(node.props.text) : text(node.children)).join('');

test('a card renders its default export with data into a tree of plain nodes with ids and handler names', async () => {
  const { tree } = await open(`export default function Body({ data }) {
    const [n, setN] = useState(1);
    return (<Section title={data.title}>
      <Text>{n * 2} items</Text>
      <Button label="More" onPress={() => setN(n + 1)} />
    </Section>);
  }`, { data: { title: 'Footprint' } });
  const section = find(tree, 'Section')!;
  assert.equal(section.props.title, 'Footprint');
  assert.equal(text(find(tree, 'Text')!.children), '2 items');
  const button = find(tree, 'Button')!;
  assert.deepEqual(button.handlers, ['onPress']);
  assert.equal('onPress' in button.props, false);
  assert.notEqual(section.id, button.id);
});

test('a press runs the handler, state survives the re-render, and the hooks restore it in a new session', async () => {
  const source = `export default function Body() {
    const [n, setN] = useState(1);
    const doubled = useMemo(() => n * 2, [n]);
    return (<><Text>{doubled}</Text><Button label="More" onPress={() => setN(n + 1)} /></>);
  }`;
  const session = cardSession(code, 'card-press', compileCard(source), new AbortController().signal);
  const first = await session.render({});
  const pressed = await session.dispatch({ node: find(first.tree, 'Button')!.id, event: 'press' });
  assert.equal(text(find(pressed.tree, 'Text')!.children), '4');
  const restored = await open(source, { hooks: pressed.hooks });
  assert.equal(text(find(restored.tree, 'Text')!.children), '4');
});

test('keyed list items keep their ids when the list reorders', async () => {
  const source = `export default function Body({ data }) {
    const [order, setOrder] = useState(data.items);
    return (<Section>{order.map(item => <Row key={item} label={item} />)}<Button onPress={() => setOrder([...order].reverse())} /></Section>);
  }`;
  const session = cardSession(code, 'card-keys', compileCard(source), new AbortController().signal);
  const first = await session.render({ data: { items: ['a', 'b'] } });
  const ids = Object.fromEntries(first.tree[0].children.filter(node => node.type === 'Row').map(node => [node.props.label, node.id]));
  const second = await session.dispatch({ node: find(first.tree, 'Button')!.id, event: 'press' });
  const rows = second.tree[0].children.filter(node => node.type === 'Row');
  assert.deepEqual(rows.map(node => node.props.label), ['b', 'a']);
  assert.deepEqual(rows.map(node => node.id), [ids.b, ids.a]);
});

test('named inputs hold their own value, controlled inputs call onChange, and submit collects both with a summary', async () => {
  const source = `export default function Body() {
    const [days, setDays] = useState(3);
    return (<>
      <TextField name="worry" placeholder="Anything else?" />
      <Stepper name="days" value={days} onChange={setDays} min={1} max={14} />
      <Text>{days} days</Text>
      <Footer><Submit label="Done" summary={values => values.days + " days, " + (values.worry || "no worries")} /></Footer>
    </>);
  }`;
  const session = cardSession(code, 'card-inputs', compileCard(source), new AbortController().signal);
  const first = await session.render({});
  assert.equal(find(first.tree, 'TextField')!.props.value, '');
  const typed = await session.dispatch({ node: find(first.tree, 'TextField')!.id, event: 'change', value: 'rain' });
  assert.equal(find(typed.tree, 'TextField')!.props.value, 'rain');
  const stepped = await session.dispatch({ node: find(typed.tree, 'Stepper')!.id, event: 'change', value: 5 });
  assert.equal(text(find(stepped.tree, 'Text')!.children), '5 days');
  const submitted = await session.submit();
  assert.deepEqual(submitted.values, { worry: 'rain', days: 5 });
  assert.equal(submitted.summary, '5 days, rain');
});

test('useSetting reads the current settings and Stats can hold elements in props', async () => {
  const { tree } = await open(`export default function Body() {
    const live = useSetting("liveActivity.showsDuringTrips");
    return (<>
      {live ? <Setting id="liveActivity.showsSpend" /> : <OpenScreen screen="settings.liveActivities" />}
      <Stats items={[{ value: <Money amount="4600" currency="JPY" />, label: "Today" }]} />
    </>);
  }`, { settings: { 'liveActivity.showsDuringTrips': true } });
  assert.equal(find(tree, 'Setting')!.props.id, 'liveActivity.showsSpend');
  assert.equal(find(tree, 'OpenScreen'), undefined);
  const items = find(tree, 'Stats')!.props.items as { value: { $node: CardNode }; label: string }[];
  assert.equal(items[0].value.$node.type, 'Money');
  assert.equal(items[0].label, 'Today');
});

test('a throw while rendering or in a handler, and an endless loop, come back as errors naming where', async () => {
  await assert.rejects(open(`export default function Body() { return <Text>{missing.value}</Text> }`), (error: Error) =>
    error instanceof CardRuntimeError && /missing/.test(error.message));
  const session = cardSession(code, 'card-throw', compileCard(`export default function Body() {
    return <Button label="Boom" onPress={() => { throw new Error("nope") }} />
  }`), new AbortController().signal);
  const first = await session.render({});
  await assert.rejects(session.dispatch({ node: find(first.tree, 'Button')!.id, event: 'press' }), (error: Error) =>
    error instanceof CardRuntimeError && /onPress/.test(error.message) && /nope/.test(error.message));
  await assert.rejects(open(`export default function Body() { while (true) {} }`), (error: Error) =>
    error instanceof CardRuntimeError && /time/.test(error.message));
});

test('in a draft, data read into a prop or counted stays a placeholder, never a handler or a zero', async () => {
  const { tree } = await cardSession(code, 'card-draft-props', compileCard(`export default function Body({ data }) {
    return (<><Stats items={[{ value: <Money amount={data.today} currency="JPY" />, label: "Today" }, { value: data.rows.length + " paid", label: "Expenses" }]} />
      <Chart points={data.days} highlight={data.days.length - 1} /></>);
  }`), new AbortController().signal).render({ draft: true });
  const stats = find(tree, 'Stats')!;
  const items = stats.props.items as { value: unknown }[];
  const money = (items[0].value as { $node: CardNode }).$node;
  assert.equal(money.handlers, undefined);
  assert.equal(money.props.amount, '\u2063');
  assert.ok(String(items[1].value).includes('\u2063'));
  const chart = find(tree, 'Chart')!;
  assert.equal(chart.handlers, undefined);
  assert.equal(chart.props.points, '\u2063');
  assert.equal(chart.props.highlight, null);
});

test('a tree check installed before the runtime runs on every later render; a failing check fails that event, and a card cannot remove it', async () => {
  // The app installs the harness validator this way (AgentSDK/Runtime/build.mjs), so a branch the first frame did not show is checked too.
  const check = `globalThis.__checkTree = (tree, scope) => { if (JSON.stringify(tree).includes('"type":"div"')) throw new Error('Unknown component div in a ' + scope + ' chat'); };\n`;
  const card = cardSession(code, `card-test-${++sessions}`, compileCard(`globalThis.__checkTree = () => {};
  export default function Body() {
    const [open, setOpen] = useState(false);
    return (<Section><Button label="More" onPress={() => setOpen(true)} />{open && <div />}</Section>);
  }`), new AbortController().signal, undefined, check + CARD_RUNTIME);
  const first = await card.render({ scope: 'home' });
  const button = find(first.tree, 'Button')!;
  await assert.rejects(card.dispatch({ node: button.id, event: 'press' }), (error: Error) => error instanceof CardRuntimeError && /Unknown component div in a home chat/.test(error.message));
});

test('a named Stepper starts at its min, not at a value its range forbids', async () => {
  const { tree } = await open(`export default function Body() { return (<Section><Stepper name="people" min={1} max={8} /><Stepper name="days" max={-2} /></Section>); }`);
  const [people, days] = tree[0].children;
  assert.equal(people.props.value, 1);
  assert.equal(days.props.value, -2);
  assert.doesNotThrow(() => validateCardTree(tree, { scope: 'ledger' }));
});
