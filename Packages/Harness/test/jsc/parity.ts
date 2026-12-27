import { checkContextText } from '../parity/context.ts';
import { checkDates } from '../parity/dates.ts';
import { checkPipeline } from '../parity/pipeline.ts';
import { checkPrompts } from '../parity/prompts.ts';
import type { Fixture } from '../parity/support.ts';
import { checkTools } from '../parity/tools.ts';
import { checkAnalysis } from '../parity/analysis.ts';
import { scriptDrafts } from '../../src/modes/code/scriptDraft.ts';

declare const read: (path: string) => string;
declare const print: (...values: unknown[]) => void;

const checks: [string, (fixture: Fixture) => string[] | Promise<string[]>][] = [
  ['prompts', checkPrompts],
  ['ledger-conversation', checkContextText],
  ['home-conversation', checkContextText],
  ['home-empty', checkContextText],
  ['compaction', checkContextText],
  ['ledger-conversation', checkPipeline],
  ['home-conversation', checkPipeline],
  ['home-empty', checkPipeline],
  ['compaction', checkPipeline],
  ['prompts', checkDates],
  ['tools-ledger', checkTools],
  ['tools-home', checkTools],
  ['ledger-conversation', checkTools],
  ['home-conversation', checkTools],
];

(async () => {
  const [root] = (globalThis as unknown as { arguments: string[] }).arguments;
  let failed = 0;
  const analysisFailures = await checkAnalysis();
  failed += analysisFailures.length;
  print(`${analysisFailures.length ? '✖' : '✔'} ledger analysis${analysisFailures.length ? '\n' + analysisFailures.join('\n') : ''}`);
  // acorn-loose runs in JavaScriptCore on the phone; a half-written script must parse there as it does in Node.
  const drawn = JSON.stringify(scriptDrafts({ code: "const p = 'Mei';\ntools.propose_expense({ merchant: '居酒屋', payer: p, consumers: ['Mei', 'Ak" }));
  const expected = JSON.stringify([{ name: 'propose_expense', arguments: { merchant: '居酒屋', payer: 'Mei', consumers: ['Mei', 'Ak'] } }]);
  if (drawn !== expected) failed++;
  print(`${drawn === expected ? '✔' : '✖'} script draft${drawn === expected ? '' : `\n${drawn}`}`);
  for (const locale of ['en-US', 'en-CN', 'en-JP']) {
    for (const [file, check] of checks) {
      const failures = await check(JSON.parse(read(`${root}/${locale}/${file}.json`)));
      if (failures.length) failed += failures.length;
      print(`${failures.length ? '✖' : '✔'} ${locale} ${file}${failures.length ? '\n' + failures.join('\n') : ''}`);
    }
  }
  print(failed ? `PARITY FAIL ${failed}` : 'PARITY OK');
})().catch(error => print(`PARITY ERROR ${error?.stack ?? error}`));
