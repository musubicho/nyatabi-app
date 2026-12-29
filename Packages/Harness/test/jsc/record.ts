import './textEncoder.ts';
import { recordContext, recordPrompts } from '../../scripts/record-context.ts';

declare const read: (path: string) => string;
declare const print: (...values: unknown[]) => void;

(async () => {
  const [path] = (globalThis as unknown as { arguments: string[] }).arguments;
  print(path.endsWith('/prompts.json') ? recordPrompts(read(path)) : await recordContext(read(path)));
})().catch(error => print(`RECORD ERROR ${error?.stack ?? error}`));
