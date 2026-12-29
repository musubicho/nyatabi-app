import assert from 'node:assert/strict';
import test from 'node:test';
import { CARD_SOURCE_LIMIT, closePartial, compileCard } from '../src/cards/compile.ts';

// Runs a compiled program with a recording h(), returning the element tree the default export builds.
function run(program: string, props: unknown = {}) {
  const h = (type: unknown, attrs: Record<string, unknown> | null, ...children: unknown[]) => ({ type: typeof type === 'function' ? type.name || 'fn' : type, props: attrs ?? {}, children });
  // The card runtime defines each component name as a global holding its tag.
  for (const name of ['Section', 'Text', 'Note']) (globalThis as Record<string, unknown>)[name] = name;
  const load = new Function(`return ${program}`)() as (...hooks: unknown[]) => (props: unknown) => unknown;
  return load(h, 'Fragment', () => [0, () => {}], (f: () => unknown) => f(), () => null)(props);
}

test('a card compiles TSX with types, fragments and expressions into a program that returns its default export', () => {
  const program = compileCard(`
    type Props = { data: { n: number } };
    export default function Body({ data }: Props) {
      const label: string = "Total";
      return (<>
        <Section title={label}><Text>{data.n * 2} items</Text></Section>
        <Note />
      </>);
    }`);
  const tree = run(program, { data: { n: 2 } }) as { type: string; children: { type: string; props: { title?: string } }[] };
  assert.equal(tree.type, 'Fragment');
  assert.equal(tree.children[0].type, 'Section');
  assert.equal(tree.children[0].props.title, 'Total');
  assert.equal(tree.children[1].type, 'Note');
});

test('a card without a default export, with imports or over the size limit is refused with a readable reason', () => {
  assert.throws(() => compileCard('function Body() { return <Text /> }'), /export default/);
  assert.throws(() => compileCard('import x from "y";\nexport default function Body() { return <Text /> }'), /import/);
  assert.throws(() => compileCard('export default function Body() { return require("fs") }'), /require/);
  assert.throws(() => compileCard(`export default function Body() { return <Text>${'a'.repeat(CARD_SOURCE_LIMIT)}</Text> }`), /8000/);
  assert.throws(() => compileCard('export default function Body() { return <Text> }'), /TSX/);
  assert.throws(() => compileCard('import { x } from "y";\nexport default function Body() { return <Text /> }'), /import/);
  // Words in the card's text are not code.
  assert.doesNotThrow(() => compileCard('export default function Body() {\n  return (<Text>\n    import your data first; it may require (once) a restart\n  </Text>);\n}'));
});

test('a half-written card is closed: open elements and brackets get their closers, a cut tag or expression is dropped', () => {
  const head = 'export default function Body({ data }) {\n  return (\n    <>\n      <Section title="Footprint">\n        <Setting id="footprint.pauseWhenStill" />\n';
  assert.equal(closePartial(head), head + '</Section></>)}');
  assert.equal(closePartial(head + '        <Setting id="footprint.au'), head + '        </Section></>)}');
  assert.equal(closePartial(head + '        <Text>{data.items.map(i => i.na'), head + '        <Text></Text></Section></>)}');
  assert.equal(closePartial(head + '      </Sect'), head + '      </Section></>)}');
  assert.equal(closePartial(head + '      </Section>\n      <Note>Use saver'), head + '      </Section>\n      <Note>Use saver</Note></>)}');
  for (const cut of [head, head + '        <Setting id="footprint.au', head + '        <Text>{data.items.map(i => i.na']) {
    assert.doesNotThrow(() => compileCard(closePartial(cut)), cut);
  }
});

test('the closer reads attributes with ">" in strings and braces, nested expressions with JSX, and template literals', () => {
  const head = 'export default function Body() {\n  const [n, set] = useState(0);\n  return (<Section title="a > b" note={`x ${n > 1 ? "}" : "{"}`}>\n    {n > 0 && <Text>{n}</Text>}\n    <Button onPress={() => set(n + 1)} label="more" />\n';
  assert.equal(closePartial(head), head + '</Section>)}');
  assert.doesNotThrow(() => compileCard(closePartial(head)));
});
