// Does a Files API upload keep its expires_after? Uploads one small fixture through the Anthropic-compatible and the OpenAI-style
// endpoints with a one-hour expiry, reads each file back, then deletes it. No model call.
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { requireKey, save } from './support.ts';

const key = requireKey();
const anthropicBase = (process.env.EVAL_BASE_URL ?? 'https://api.deepseek.com/anthropic').replace(/\/$/, '');
const openaiBase = anthropicBase.replace(/\/anthropic$/, '');
const out = process.argv[2] ?? `evals/results/${new Date().toISOString().slice(0, 10)}-image-file-expiry`;
const image = readFileSync('evals/fixtures/receipt-tax-alipay.png');
const BETA = { 'anthropic-beta': 'files-api-2025-04-14' };

async function probe(name: string, url: string, extra: Record<string, string>) {
  const form = new FormData();
  form.append('purpose', 'user_data');
  form.append('expires_after[anchor]', 'created_at');
  form.append('expires_after[seconds]', '3600');
  form.append('file', new Blob([image], { type: 'image/png' }), 'receipt-tax-alipay.png');
  const auth = { authorization: `Bearer ${key}`, 'x-api-key': key, ...extra };
  const up = await fetch(`${url}/files`, { method: 'POST', headers: auth, body: form });
  const uploaded: any = await up.json().catch(() => null);
  const id = uploaded?.id;
  const read = id ? await fetch(`${url}/files/${id}`, { headers: auth }) : null;
  const readBody = read ? await read.json().catch(() => null) : null;
  const del = id ? await fetch(`${url}/files/${id}`, { method: 'DELETE', headers: auth }) : null;
  return { name, uploadStatus: up.status, uploaded, readStatus: read?.status, read: readBody, deleteStatus: del?.status };
}

const rows = [await probe('anthropic', `${anthropicBase}/v1`, BETA), await probe('openai', openaiBase, {})];
save(join(out, 'raw.json'), { date: new Date().toISOString(), rows });
const lines = ['# Files API expires_after probe', '', `- Date: ${new Date().toISOString()}`, `- Endpoints: ${anthropicBase}/v1/files, ${openaiBase}/files`,
  `- Command: \`node --env-file=evals/.env evals/image-file-expiry.ts ${out}\``, '', '| Endpoint | upload | read | expiry fields on read | delete |', '|---|---|---|---|---|',
  ...rows.map(r => `| ${r.name} | ${r.uploadStatus} | ${r.readStatus ?? '-'} | ${JSON.stringify(Object.fromEntries(Object.entries(r.read ?? {}).filter(([k]) => /expire/i.test(k))))} | ${r.deleteStatus ?? '-'} |`)];
save(join(out, 'summary.md'), lines.join('\n') + '\n');
console.log(lines.join('\n'));
console.log(JSON.stringify(rows, null, 1));
