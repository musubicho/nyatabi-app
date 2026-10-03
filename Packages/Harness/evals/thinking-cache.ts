import type { Context, Model } from '@earendil-works/pi-ai';
import { createRuntimeStreamFn } from '../src/agent/modelsRuntime.ts';
import { chatSystemPrompt } from '../src/prompts/chat.ts';
import { toolDefinitions } from '../src/tools/definitions/index.ts';
import { model as config, requireKey, save } from './support.ts';

const model = { ...config, maxTokens: 4096 } as unknown as Model<'anthropic-messages'>;
const stream = createRuntimeStreamFn(requireKey(), globalThis.fetch);
const tools = toolDefinitions('trip').map(({ name, description, parameters }) => ({ name, description, parameters }));
const filler = Array.from({ length: 40 }, (_, i) => `- 1/${8 + (i % 5)} ${10 + (i % 12)}:00 记录 ${i}：便利店 ${300 + i * 17} JPY, paid by 小明, split by 2`).join('\n');
const wait = (ms: number) => new Promise(resolve => setTimeout(resolve, ms));
const off = { onPayload: (p: unknown) => ({ ...(p as object), thinking: { type: 'disabled' } }) };

async function call(context: Context, disabled: boolean) {
  const message = await (await stream(model, context, disabled ? off : {})).result();
  const u = message.usage as unknown as { request?: { input: number; cacheRead: number } };
  return { message, input: u.request?.input ?? -1, cacheRead: u.request?.cacheRead ?? -1, thinking: message.content.some(c => c.type === 'thinking'), stop: message.stopReason };
}

const results: unknown[] = [];

async function arm(label: string, first: boolean, second: boolean) {
  const nonce = `${label}-${Date.now()}`;
  const context: Context = {
    systemPrompt: `${chatSystemPrompt('trip', true)}\n\nrun ${nonce}`,
    tools: tools as never,
    messages: [{ role: 'user', content: `<context>\n<expenses>\n${filler}\n</expenses>\n</context>`, timestamp: 1 },
      { role: 'user', content: '<sent_at>2027-01-10 Sun 12:10 +09:00</sent_at>\n美ら海水族馆值得去吗？两三句话回答，不要调用工具。', timestamp: 2 }],
  };
  const a = await call(context, !first);
  await wait(8000);
  context.messages.push(a.message, { role: 'user', content: '<compaction_request>\n用一句话总结上面的对话，放在 <summary></summary> 里。不要调用工具。\n</compaction_request>', timestamp: 3 });
  const b = await call(context, !second);
  results.push({ label, first, second, call1: { input: a.input, cacheRead: a.cacheRead }, call2: { input: b.input, cacheRead: b.cacheRead } });
  console.log(`${label}: call1 thinking=${first ? 'on' : 'off'} → input ${a.input}, cacheRead ${a.cacheRead}, gotThinking ${a.thinking}, ${a.stop} | call2 thinking=${second ? 'on' : 'off'} → input ${b.input}, cacheRead ${b.cacheRead}, gotThinking ${b.thinking}, ${b.stop}`);
}

await arm('A-on-on', true, true);
await arm('B-on-off', true, false);
await arm('C-off-off', false, false);
await arm('D-off-on', false, true);
if (process.argv[2]) save(process.argv[2], { model: config.id, date: new Date().toISOString(), results });
