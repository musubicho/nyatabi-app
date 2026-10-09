import { readFileSync } from 'node:fs';
import { syncPush } from './support.ts';

const input = JSON.parse(readFileSync(0, 'utf8'));
process.stdout.write(JSON.stringify(await syncPush(input.url, input.token, input.actions, input.register)));
