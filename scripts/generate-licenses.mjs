import { readFile, writeFile } from 'node:fs/promises';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { detectLicense, licenseText } from './licenses.mjs';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const out = join(root, 'App/Resources/Licenses.json');
const readJSON = async (path) => JSON.parse(await readFile(join(root, path), 'utf8'));

const current = await readFile(out, 'utf8').catch(() => '[]');
const previous = JSON.parse(current);
const checkouts = [
  process.env.SOURCE_PACKAGES_DIR && join(process.env.SOURCE_PACKAGES_DIR, 'checkouts'),
  join(root, 'DerivedData/SourcePackages/checkouts'),
  join(root, 'Packages/LedgerKit/.build/checkouts'),
].filter(Boolean);

const swift = [];
for (const pin of (await readJSON('Package.resolved')).pins) {
  const name = pin.location.split('/').pop().replace(/\.git$/, '');
  let text = null;
  for (const dir of checkouts) {
    text = await licenseText(join(dir, name));
    if (text) break;
  }
  // Xcode may keep packages outside these folders; reuse the last generated text while the version is unchanged.
  const kept = previous.find((item) => item.name === name && item.version === pin.state.version);
  if (!text && !kept) throw new Error(`No LICENSE found for ${name} ${pin.state.version}; resolve Swift packages first.`);
  swift.push(text ? { name, version: pin.state.version, license: detectLicense(text), url: pin.location.replace(/\.git$/, ''), text } : kept);
}

const extras = await Promise.all((await readJSON('scripts/licenses-extra.json')).map(async ({ file, ...item }) => ({
  ...item,
  text: (await readFile(join(root, file), 'utf8')).trim(),
})));

const all = [...(await readJSON('Packages/AgentSDK/Runtime/licenses.json')), ...swift, ...extras]
  .sort((a, b) => a.name.localeCompare(b.name, 'en', { sensitivity: 'base' }));
const next = JSON.stringify(all, null, 2) + '\n';
if (next !== current) await writeFile(out, next);
