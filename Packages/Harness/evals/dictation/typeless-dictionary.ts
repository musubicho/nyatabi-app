// Pulls the user's Typeless dictionary out of Typeless's Chromium HTTP cache (the app keeps no other local copy):
// every cached /user/dictionary/list response, brotli-decoded and merged by id. Output stays in the private bench dir.
// Usage: node evals/dictation/typeless-dictionary.ts <bench-dir>
import { readdirSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { brotliDecompressSync, gunzipSync } from 'node:zlib';

const dir = process.argv[2];
if (!dir) throw new Error('usage: typeless-dictionary.ts <bench-dir>');
const cache = process.env.TYPELESS_CACHE ?? join(homedir(), 'Library/Application Support/Typeless/Partitions/no-proxy-session/Cache/Cache_Data');
// Chromium simple cache entry: 24-byte header, the key, the body, then an end record starting with this magic.
const endMagic = Buffer.from('d8410d97456ffaf4', 'hex');

interface Word { user_dictionary_id: string; term: string; lang: string; category: string; created_at: string; auto: boolean }
const words = new Map<string, Word>();
for (const name of readdirSync(cache)) {
  if (!statSync(join(cache, name)).isFile()) continue;
  const bytes = readFileSync(join(cache, name));
  if (bytes.length < 24) continue;
  const keyLength = bytes.readUInt32LE(12);
  const key = bytes.subarray(24, 24 + keyLength).toString('utf8');
  if (!key.includes('api.typeless.com/user/dictionary/list')) continue;
  const end = bytes.indexOf(endMagic, 24 + keyLength);
  const body = bytes.subarray(24 + keyLength, end);
  const headers = bytes.subarray(end).toString('latin1').toLowerCase();
  const text = headers.includes('content-encoding:br') || headers.includes('content-encoding: br') ? brotliDecompressSync(body)
    : headers.includes('gzip') ? gunzipSync(body) : body;
  for (const word of (JSON.parse(text.toString('utf8')).data?.words ?? []) as Word[]) words.set(word.user_dictionary_id, word);
}
const terms = [...words.values()].map((word) => ({ term: word.term, lang: word.lang, category: word.category, createdAt: word.created_at, auto: word.auto }));
writeFileSync(join(dir, 'dictionary.json'), JSON.stringify(terms, null, 1));
console.log(`${terms.length} terms → ${join(dir, 'dictionary.json')}`);
