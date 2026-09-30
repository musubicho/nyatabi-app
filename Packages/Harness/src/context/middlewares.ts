import { graphemeCount } from '../foundation.ts';
import { homeText, ledgerSections, proposalCardsText, renderOverview } from '../ledger/context.ts';
import type { Contribution, Env, HarnessStore, LedgerReader, SnapshotEntry } from '../ports.ts';
import type { ContextAssembly, Middleware } from './pipeline.ts';
import { attr, esc } from './tags.ts';

export function memoryMiddleware(store: HarnessStore, reader: LedgerReader): Middleware {
  return {
    id: 'memory',
    async collect(context: ContextAssembly): Promise<Contribution[]> {
      const conversation = await reader.conversation(context.conversationId);
      if (!conversation) throw new Error('Agent 消息格式或顺序无效');
      let budget = 6000;
      let additions = 0;
      const result: Contribution[] = [];
      for (const memory of await store.memories((conversation.ledgerId as string | null) ?? null)) {
        if (memory.sourceSessionId === context.sessionId) continue;
        const source = `memory:${memory.id}`;
        const prior = context.previousContributions.findLast(c => c.source === source);
        if (prior?.id === `memory:${memory.id}:v${memory.version}`) continue;
        if (memory.deleted && !prior) continue;
        const head = `<memory key="${attr(memory.key)}" version="${memory.version}"`;
        const text = memory.deleted
          ? `${head} revoked="true">Revoked; no longer a preference or rule.</memory>`
          : `${head} scope="${memory.ledgerId === null ? 'user' : 'ledger'}" source="${attr(memory.sourceMessageId ?? 'user')}">${esc(memory.text)}</memory>`;
        if (!prior) {
          const length = graphemeCount(text);
          if (additions >= 20 || length > budget) continue;
          additions++;
          budget -= length;
        }
        result.push({
          id: `${memory.id}:v${memory.version}`, kind: 'memory',
          placement: context.isNewSession ? 'sessionStart' : context.isAfterTools ? 'afterToolResults' : 'beforeCurrentUserMessage',
          content: [{ type: 'text', text }], source, sourceSessionId: memory.sourceSessionId ?? undefined,
        });
      }
      return result;
    },
  };
}

export interface ChatScope {
  kind: 'ledger' | 'home';
  ledgerId: string | null;
  defaultTargetId: string | null;
}

const LISTS = new Set(['expenses', 'plans', 'cards']);
const CHANGES = 'update="changes"';
// Measured in evals/results/2026-10-01-delta-accuracy-60: with changes only, the model misses cards added several blocks back.
const WHOLE_EVERY = { changes: 4, chars: 16_000 };

function dueForWhole(sent: string[], history: SnapshotEntry[]): boolean {
  const whole = sent.findLastIndex(text => !text.includes(CHANGES));
  if (sent.length - whole >= WHOLE_EVERY.changes) return true;
  const marker = JSON.stringify(sent[whole]).slice(1, -1);
  const at = history.findLastIndex(entry => JSON.stringify(entry.message).includes(marker));
  return at >= 0 && history.slice(at + 1).reduce((sum, entry) => sum + JSON.stringify(entry.message).length, 0) >= WHOLE_EVERY.chars;
}

function minus(lines: string[], other: string[]): string[] {
  const left = [...other];
  return lines.filter(line => {
    const index = left.indexOf(line);
    if (index < 0) return true;
    left.splice(index, 1);
    return false;
  });
}

const body = (text: string) => text.split('\n').slice(1, -1);

function seenLines(sent: string[]): string[] {
  let lines: string[] = [];
  for (const text of sent) {
    if (!text.split('\n', 1)[0].includes(CHANGES)) {
      lines = body(text);
      continue;
    }
    let mode = '';
    for (const line of body(text)) {
      if (line === '<added>' || line === '<removed>') mode = line;
      else if (line.startsWith('</')) mode = '';
      else if (mode === '<added>') lines.push(line);
      else if (mode === '<removed>') lines = minus(lines, [line]);
    }
  }
  return lines;
}

function listChanges(sent: string[], text: string): string | null {
  if (!sent.length) return text;
  const tag = /^<(\w+)/.exec(text)![1];
  const before = seenLines(sent);
  const after = body(text);
  const added = minus(after, before);
  const removed = minus(before, after);
  if (!added.length && !removed.length) return null;
  const delta = [
    `<${tag} ${CHANGES}>`,
    ...(added.length ? ['<added>', ...added, '</added>'] : []),
    ...(removed.length ? ['<removed>', ...removed, '</removed>'] : []),
    `</${tag}>`,
  ].join('\n');
  return delta.length < text.length ? delta : text;
}

const ELEMENT = /<([a-z_]+)(?=[\s/>])[^>]*?(?:\/>|>[\s\S]*?<\/\1>)/g;

function overviewState(sent: string[]): Map<string, string> {
  const fields = new Map<string, string>();
  for (const text of sent) {
    for (const match of body(text).join('\n').matchAll(ELEMENT)) fields.set(match[1], match[0]);
  }
  return fields;
}

function overviewChanges(sent: string[], fields: string[]): string | null {
  if (!sent.length) return renderOverview(fields);
  const before = overviewState(sent);
  const after = new Map(fields.map(item => [/^<([a-z_]+)/.exec(item)![1], item]));
  const changed = [...after].filter(([tag, item]) => before.get(tag) !== item).map(([, item]) => item);
  const cleared = [...before.keys()].filter(tag => !after.has(tag) && before.get(tag) !== `<${tag} cleared="true"/>`).map(tag => `<${tag} cleared="true"/>`);
  if (!changed.length && !cleared.length) return null;
  return `<overview_update>\n${[...changed, ...cleared].join('\n')}\n</overview_update>`;
}

export function ledgerMiddleware(reader: LedgerReader, env: Env, scope: ChatScope, runId: string): Middleware {
  return {
    id: 'ledger',
    async collect(context) {
      const result: Contribution[] = [];
      const sentFor = (source: string) => context.previousContributions.filter(c => c.source === source)
        .map(c => (c.content.length === 1 && c.content[0].type === 'text' ? c.content[0].text : ''));
      const add = (name: string, text: string | null) => {
        if (text == null) return;
        result.push({
          id: `${runId}:${name}`, kind: context.isNewSession ? 'sessionContext' : 'systemReminder',
          placement: context.isNewSession ? 'sessionStart' : 'beforeCurrentUserMessage',
          content: [{ type: 'text', text }], source: `ledger-state:${name}`,
        });
      };
      const changes = (name: string, full: string | null) => {
        const sent = sentFor(`ledger-state:${name}`);
        if (full == null) return sent.length && sent.at(-1) !== `<${name}/>` ? `<${name}/>` : null;
        if (!LISTS.has(name)) return sent.at(-1) === full ? null : full;
        const delta = listChanges(sent, full);
        return delta != null && delta !== full && dueForWhole(sent, context.history) ? full : delta;
      };
      const cards = await proposalCardsText(reader, context.conversationId);
      if (scope.kind === 'home') {
        const home = await homeText(reader, env);
        add('home', sentFor('ledger-state:home').at(-1) === home ? null : home);
      } else {
        const { overview, ...sections } = await ledgerSections(reader, env, scope.ledgerId!, context.conversationId);
        add('overview', overviewChanges(sentFor('ledger-state:overview'), overview));
        for (const [name, full] of Object.entries(sections)) add(name, changes(name, full));
      }
      add('cards', changes('cards', cards));
      return result;
    },
  };
}

export function chatMiddleware(store: HarnessStore, reader: LedgerReader, env: Env, scope: ChatScope, runId: string): Middleware[] {
  return [memoryMiddleware(store, reader), ledgerMiddleware(reader, env, scope, runId)];
}
