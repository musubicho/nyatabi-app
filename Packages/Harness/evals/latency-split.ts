import { model, requireKey, save } from './support.ts';

const key = requireKey();
const runs = Number(process.env.RUNS ?? 4);
const openRouter = new URL(model.baseUrl).hostname === 'openrouter.ai';
const prompt = (i: number) => `我们三个人在冲绳，今天午饭 ${4500 + i * 100} 日元我付的，晚饭 7200 日元小周付的。帮我算一下每人应该承担多少，谁该给谁多少钱？用两三句话回答。`;

type Row = { thinking: string; firstByteMs: number; firstTextMs: number; totalMs: number; output: number; thinkingTokens: number; id?: string; routerMs?: number; upstreamMs?: number; hopMs?: number };

const arms: Record<string, object> = {
  off: { thinking: { type: 'disabled' } },
  default: {},
  adaptive: { thinking: { type: 'adaptive' } },
  low: { thinking: { type: 'adaptive' }, output_config: { effort: 'low' } },
  medium: { thinking: { type: 'adaptive' }, output_config: { effort: 'medium' } },
};
const chosen = (process.env.ARMS ?? 'off,default').split(',');

async function once(i: number, thinking: string): Promise<Row> {
  const body = { model: model.id, max_tokens: 2000, stream: true, messages: [{ role: 'user', content: prompt(i) }], ...arms[thinking] };
  const started = performance.now();
  const response = await fetch(`${model.baseUrl}/v1/messages`, { method: 'POST', headers: { 'x-api-key': key, 'anthropic-version': '2023-06-01', 'content-type': 'application/json' }, body: JSON.stringify(body) });
  if (!response.ok || !response.body) throw new Error(`${response.status} ${await response.text()}`);
  const decoder = new TextDecoder();
  let buffer = '', firstByte = 0, firstText = 0, output = 0, thinkingTokens = 0, id: string | undefined;
  for await (const chunk of response.body) {
    firstByte ||= performance.now() - started;
    buffer += decoder.decode(chunk, { stream: true });
    let end;
    while ((end = buffer.indexOf('\n')) >= 0) {
      const line = buffer.slice(0, end);
      buffer = buffer.slice(end + 1);
      if (!line.startsWith('data: ') || line === 'data: [DONE]') continue;
      const event = JSON.parse(line.slice(6));
      if (event.type === 'message_start') id = event.message.id;
      if (event.type === 'content_block_delta' && event.delta.type === 'text_delta') firstText ||= performance.now() - started;
      if (event.usage) {
        output = event.usage.output_tokens ?? output;
        thinkingTokens = event.usage.output_tokens_details?.thinking_tokens ?? thinkingTokens;
      }
    }
  }
  return { thinking, firstByteMs: Math.round(firstByte), firstTextMs: Math.round(firstText), totalMs: Math.round(performance.now() - started), output, thinkingTokens, id };
}

// OpenRouter publishes generation stats tens of seconds after the response.
async function routerStats(row: Row): Promise<void> {
  for (let attempt = 0; attempt < 20; attempt++) {
    const data = (await (await fetch(`https://openrouter.ai/api/v1/generation?id=${row.id}`, { headers: { authorization: `Bearer ${key}` } })).json()).data;
    if (data) {
      row.routerMs = data.latency;
      row.upstreamMs = data.provider_responses?.at(-1)?.latency;
      row.hopMs = row.firstByteMs - data.latency;
      return;
    }
    await new Promise(resolve => setTimeout(resolve, 6000));
  }
}

const rows: Row[] = [];
for (let i = 0; i < runs; i++) for (const thinking of chosen) rows.push(await once(i, thinking));
if (openRouter) for (const row of rows) await routerStats(row);
console.table(rows.map(({ id, ...row }) => row));
if (process.argv[2]) save(process.argv[2], { model: model.id, baseUrl: model.baseUrl, date: new Date().toISOString(), rows });
