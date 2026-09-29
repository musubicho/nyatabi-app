import { checkContextText } from '../parity/context.ts';
import { checkDates } from '../parity/dates.ts';
import { checkMemory } from '../parity/memory.ts';
import { checkPipeline } from '../parity/pipeline.ts';
import { checkPrompts } from '../parity/prompts.ts';
import type { Fixture } from '../parity/support.ts';
import { checkTools } from '../parity/tools.ts';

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
  ['ledger-conversation', checkMemory],
];

(async () => {
  const [root] = (globalThis as unknown as { arguments: string[] }).arguments;
  let failed = 0;
  for (const locale of ['en-US', 'en-CN', 'en-JP']) {
    for (const [file, check] of checks) {
      const failures = await check(JSON.parse(read(`${root}/${locale}/${file}.json`)));
      if (failures.length) failed += failures.length;
      print(`${failures.length ? '✖' : '✔'} ${locale} ${file}${failures.length ? '\n' + failures.join('\n') : ''}`);
    }
  }
  print(failed ? `PARITY FAIL ${failed}` : 'PARITY OK');
})().catch(error => print(`PARITY ERROR ${error?.stack ?? error}`));
