// Does DeepSeek's prefix cache cover an image sent as a Files API file_id, as it does (or not) for inline base64?
// Calls the Anthropic-compatible endpoint directly: pi-ai has no file image source yet.
import { randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { basename, join } from 'node:path';
import { requireKey, save } from './support.ts';

const key = requireKey();
const base = (process.env.EVAL_BASE_URL ?? 'https://api.deepseek.com/anthropic').replace(/\/$/, '');
const modelId = process.env.EVAL_MODEL ?? 'deepseek-flash';
const out = process.argv[2] ?? `evals/results/${new Date().toISOString().slice(0, 10)}-image-file-cache`;
const fixture = process.env.EVAL_IMAGE ?? 'evals/fixtures/receipt-pages-1.jpg';
const waitMs = Number(process.env.EVAL_CACHE_WAIT_MS ?? 10_000);
const BETA = 'files-api-2025-04-14';
// EVAL_UPLOAD=openai uploads through the OpenAI-style /files endpoint, the one that reports expires_at; the id is shared by the account.
const uploadVia = process.env.EVAL_UPLOAD ?? 'anthropic';
const filesURL = uploadVia === 'openai' ? `${base.replace(/\/anthropic$/, '')}/files` : `${base}/v1/files`;
const headers = { 'x-api-key': key, 'anthropic-version': '2023-06-01' };

const image = readFileSync(fixture);
const mimeType = fixture.endsWith('.png') ? 'image/png' : 'image/jpeg';
const sleep = (ms: number) => new Promise(resolve => setTimeout(resolve, ms));

// A fixed instruction block long enough that the text part of the prefix spans several cache units.
const RULES = Array.from({ length: 40 }, (_, i) => `Rule ${i + 1}: read amounts exactly as printed, keep the currency, and never guess a value that is not visible on the receipt.`).join('\n');
const system = (nonce: string) => `run ${nonce}\nYou read receipts for a travel ledger.\n${RULES}`;
const Q1 = 'What is the total amount on this receipt? Answer with the amount and currency only.';
const Q2 = 'What is the merchant name? Answer with the name only.';

async function upload(expires: boolean) {
  const form = new FormData();
  form.append('purpose', 'user_data');
  if (expires) { form.append('expires_after[anchor]', 'created_at'); form.append('expires_after[seconds]', '3600'); }
  form.append('file', new Blob([image], { type: mimeType }), basename(fixture));
  const started = Date.now();
  const response = await fetch(filesURL, { method: 'POST', headers: { ...headers, authorization: `Bearer ${key}`, 'anthropic-beta': BETA }, body: form });
  const body = await response.json().catch(() => null);
  return { status: response.status, ms: Date.now() - started, body };
}

async function call(nonce: string, source: unknown, turns: 1 | 2, previous?: string) {
  const content = [{ type: 'image', source }, { type: 'text', text: Q1 }];
  const messages: unknown[] = [{ role: 'user', content }];
  if (turns === 2) messages.push({ role: 'assistant', content: previous ?? '' }, { role: 'user', content: Q2 });
  const started = Date.now();
  const response = await fetch(`${base}/v1/messages`, {
    method: 'POST',
    headers: { ...headers, 'content-type': 'application/json', 'anthropic-beta': BETA },
    body: JSON.stringify({ model: modelId, max_tokens: 200, system: system(nonce), messages, thinking: { type: 'disabled' } }),
  });
  const body: any = await response.json().catch(() => null);
  const usage = body?.usage ?? null;
  const reply = Array.isArray(body?.content) ? body.content.filter((b: any) => b.type === 'text').map((b: any) => b.text).join('') : null;
  return { status: response.status, ms: Date.now() - started, usage, reply, error: response.ok ? undefined : body };
}

async function textOnly(nonce: string) {
  const response = await fetch(`${base}/v1/messages`, {
    method: 'POST', headers: { ...headers, 'content-type': 'application/json' },
    body: JSON.stringify({ model: modelId, max_tokens: 20, system: system(nonce), messages: [{ role: 'user', content: Q1 }], thinking: { type: 'disabled' } }),
  });
  const body: any = await response.json().catch(() => null);
  return { status: response.status, usage: body?.usage ?? null };
}

const totalInput = (u: any) => u ? (u.input_tokens ?? 0) + (u.cache_read_input_tokens ?? 0) + (u.cache_creation_input_tokens ?? 0) : null;

const result: any = { date: new Date().toISOString(), model: modelId, base, uploadVia, filesURL, fixture, imageBytes: image.length, waitMs };
let uploaded = await upload(true);
result.uploadWithExpiry = { status: uploaded.status, ms: uploaded.ms, body: uploaded.body };
if (uploaded.status >= 400) {
  uploaded = await upload(false);
  result.uploadWithoutExpiry = { status: uploaded.status, ms: uploaded.ms, body: uploaded.body };
}
const fileId: string | undefined = uploaded.body?.id;
if (!fileId) { save(join(out, 'raw.json'), result); throw new Error(`upload failed: ${uploaded.status} ${JSON.stringify(uploaded.body)}`); }

result.baseline = await textOnly(randomUUID());
const arms: Record<string, unknown> = {
  file: { type: 'file', file_id: fileId },
  base64: { type: 'base64', media_type: mimeType, data: image.toString('base64') },
};
result.arms = {};
for (const [name, source] of Object.entries(arms)) {
  const nonce = randomUUID();
  const first = await call(nonce, source, 1);
  await sleep(waitMs);
  const repeat = await call(nonce, source, 1);
  await sleep(waitMs * 3);
  const repeatLater = await call(nonce, source, 1);
  await sleep(waitMs);
  const nextTurn = await call(nonce, source, 2, first.reply ?? '');
  result.arms[name] = { first, repeat, repeatLater, nextTurn };
  console.log(name, JSON.stringify({ first: first.usage, repeat: repeat.usage, repeatLater: repeatLater.usage, nextTurn: nextTurn.usage }));
}

const del = await fetch(`${filesURL}/${fileId}`, { method: 'DELETE', headers: { ...headers, authorization: `Bearer ${key}`, 'anthropic-beta': BETA } });
result.deleteStatus = del.status;
save(join(out, 'raw.json'), result);

const row = (label: string, r: any) => `| ${label} | ${r.status} | ${r.usage?.input_tokens ?? '-'} | ${r.usage?.cache_read_input_tokens ?? '-'} | ${totalInput(r.usage) ?? '-'} | ${r.ms} | ${(r.reply ?? JSON.stringify(r.error ?? '')).replace(/\n/g, ' ').slice(0, 60)} |`;
const lines = [
  `# Image file_id vs base64: prefix cache`, '',
  `- Date: ${result.date}`, `- Model: ${modelId} via ${base}`, `- Image: ${fixture} (${image.length} bytes)`,
  `- Command: \`${uploadVia === 'openai' ? 'EVAL_UPLOAD=openai ' : ''}node --env-file=evals/.env evals/image-file-cache.ts ${out}\``, `- Upload endpoint: ${filesURL}`,
  `- Upload with expires_after: HTTP ${result.uploadWithExpiry.status}${result.uploadWithoutExpiry ? `; without: HTTP ${result.uploadWithoutExpiry.status}` : ''}; file deleted: HTTP ${result.deleteStatus}`,
  `- Text-only baseline input tokens: ${totalInput(result.baseline.usage)}`, '',
  '| Call | HTTP | input (miss) | cache read | total input | ms | reply |', '|---|---|---|---|---|---|---|',
];
for (const [name, r] of Object.entries<any>(result.arms)) {
  lines.push(row(`${name} · first`, r.first), row(`${name} · repeat +${waitMs / 1000}s`, r.repeat), row(`${name} · repeat +${waitMs * 4 / 1000}s`, r.repeatLater), row(`${name} · next turn`, r.nextTurn));
}
save(join(out, 'summary.md'), lines.join('\n') + '\n');
console.log(lines.join('\n'));
