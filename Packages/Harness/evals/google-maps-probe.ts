import { resolve, join } from 'node:path';
import { save } from './support.ts';

const out = resolve(process.argv[2] ?? 'evals/results/2026-10-12-google-maps-probe');
const rows: unknown[] = [];
const checks: { provider: string; url: string; key: string | undefined; body: unknown; headers: Record<string, string> }[] = [
  { provider: 'lite', url: 'https://mapstools.googleapis.com/mcp', key: process.env.GOOGLE_MAPS_LITE_API_KEY,
    body: { jsonrpc: '2.0', id: 1, method: 'tools/list', params: {} }, headers: { Accept: 'application/json, text/event-stream' } },
  { provider: 'places', url: 'https://places.googleapis.com/v1/places:searchText', key: process.env.GOOGLE_PLACES_API_KEY,
    body: { textQuery: 'restaurants near Chinatown Singapore', pageSize: 1 }, headers: { 'X-Goog-FieldMask': 'places.id' } },
];
for (const check of checks) {
  if (!check.key) throw new Error(`Missing ${check.provider} key`);
  const start = Date.now();
  try {
    const response = await fetch(check.url, { method: 'POST', signal: AbortSignal.timeout(30000),
      headers: { 'Content-Type': 'application/json', 'X-Goog-Api-Key': check.key, ...check.headers }, body: JSON.stringify(check.body) });
    const raw = (await response.text()).split(check.key).join('[REDACTED]');
    let body: unknown;
    try { body = JSON.parse(raw); } catch { body = raw; }
    rows.push({ provider: check.provider, status: response.status, durationMs: Date.now() - start,
      tools: (body as any)?.result?.tools?.map((tool: any) => tool.name), placeIds: (body as any)?.places?.map((place: any) => place.id) });
    console.log(`${check.provider}: HTTP ${response.status}`);
  } catch (error) {
    rows.push({ provider: check.provider, error: String(error).split(check.key).join('[REDACTED]') });
    console.log(`${check.provider}: transport failed`);
  }
}
save(join(out, 'raw.json'), { date: new Date().toISOString(), model: 'none (API preflight only)', rows });
save(join(out, 'summary.md'), `# Google Maps API preflight\n\nDate: ${new Date().toISOString()}\nModel: none; no model request.\nCommand (Packages/Harness): \`node --env-file=evals/.env.maps evals/google-maps-probe.ts ${process.argv[2] ?? 'evals/results/2026-10-12-google-maps-probe'}\`\n\nGrounding Lite tools/list and Places Text Search IDs-only, one request each. No API keys or request headers stored. Only status, tool names and place IDs are stored (Google Maps terms).\n`);
