import { copyFile, mkdir, readFile, writeFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { build } from 'rolldown';
import { detectLicense, licenseText, mitText, repositoryURL } from '../../../scripts/licenses.mjs';

const { output } = await build({
  input: 'src/jsc.ts',
  platform: 'browser',
  transform: {
    target: 'es2022',
    define: { 'process.env.NODE_ENV': '"production"' },
  },
  output: {
    format: 'iife',
    name: 'NyatabiAgent',
    file: 'dist/agent.js',
    minify: true,
    codeSplitting: false,
  },
});

const published = "../Sources/AgentClient/Resources/agent.js";
await mkdir(dirname(published), { recursive: true });
await copyFile("dist/agent.js", published);

// The app runs show_card cards itself (AgentClient.CardSession) with the same runtime the harness rendered them with, after the
// harness's tree check (src/cardCheck.ts), which the runtime takes at startup and runs on every frame.
const { CARD_RUNTIME } = await import('../../Harness/src/cards/runtime.ts');
const { output: [check] } = await build({
  input: 'src/cardCheck.ts',
  platform: 'browser',
  transform: { target: 'es2022' },
  output: { format: 'iife', minify: true, codeSplitting: false },
  write: false,
});
await writeFile("../Sources/AgentClient/Resources/card-runtime.js", check.code + '\n' + CARD_RUNTIME);

const packageDirs = new Set(output[0].moduleIds.map((id) => id.match(/^(.*node_modules\/(?:@[^/]+\/)?[^/]+)\//)?.[1]).filter(Boolean));
const licenses = new Map();
for (const dir of packageDirs) {
  const meta = JSON.parse(await readFile(join(dir, 'package.json'), 'utf8'));
  const text = await licenseText(dir);
  const license = typeof meta.license === 'string' ? meta.license : meta.license?.type ?? (text && detectLicense(text));
  const author = (typeof meta.author === 'string' ? meta.author : meta.author?.name)?.replace(/\s*[<(].*$/, '');
  if (!text && license !== 'MIT') throw new Error(`${meta.name} ships no LICENSE file and is not MIT; add its text by hand.`);
  licenses.set(`${meta.name}@${meta.version}`, {
    name: meta.name,
    version: meta.version,
    license: license ?? null,
    url: repositoryURL(meta.repository) ?? meta.homepage ?? null,
    text: text ?? mitText(author ?? meta.name),
  });
}
const sorted = [...licenses.values()].sort((a, b) => a.name.localeCompare(b.name));
await writeFile('licenses.json', JSON.stringify(sorted, null, 2) + '\n');
