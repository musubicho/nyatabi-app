import { graphemeCount } from '../foundation.ts';
import { homeText, ledgerSections, proposalCardsText } from '../ledger/context.ts';
import { clockText } from '../ledger/trip.ts';
import type { Contribution, Env, HarnessStore, LedgerReader } from '../ports.ts';
import type { ContextAssembly, Middleware } from './pipeline.ts';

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
        const text = memory.deleted
          ? `记忆 ${memory.key} 已被撤销，不再作为偏好或规则使用。`
          : `${memory.ledgerId === null ? '用户明确的长期偏好' : '当前账本规则'}：${memory.text}\n来源消息：${memory.sourceMessageId ?? '用户管理'}；版本：${memory.version}`;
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

export function clockMiddleware(reader: LedgerReader, env: Env, scope: ChatScope, runId: string): Middleware {
  return {
    id: 'session',
    async collect(context) {
      if (context.isAfterTools) return [];
      const ledger = scope.kind === 'ledger' && scope.ledgerId ? await reader.ledger(scope.ledgerId) : null;
      const text = clockText(env, ledger);
      const previous = context.previousContributions.findLast(c => c.source === 'harness.clock');
      if (previous?.content[0]?.type === 'text' && previous.content[0].text === text) return [];
      return [{
        id: `${runId}:clock`, kind: context.isNewSession ? 'sessionContext' : 'systemReminder',
        placement: context.isNewSession ? 'sessionStart' : 'beforeCurrentUserMessage', content: [{ type: 'text', text }], source: 'harness.clock',
      }];
    },
  };
}

export interface ChatScope {
  kind: 'ledger' | 'home';
  ledgerId: string | null;
  defaultTargetId: string | null;
}

export function ledgerMiddleware(reader: LedgerReader, env: Env, scope: ChatScope, runId: string): Middleware {
  return {
    id: 'ledger',
    async collect(context) {
      const cards = await proposalCardsText(reader, context.conversationId);
      const sections: [string, string | null][] = scope.kind === 'ledger'
        ? Object.entries(await ledgerSections(reader, env, scope.ledgerId!, context.conversationId))
        : [['overview', await homeText(reader, env)]];
      const result: Contribution[] = [];
      for (const [name, text] of [...sections, ['cards', cards] as [string, string | null]]) {
        if (text == null) continue;
        const source = `ledger-state:${name}`;
        const previous = context.previousContributions.findLast(c => c.source === source);
        if (previous && previous.content.length === 1 && previous.content[0].type === 'text' && previous.content[0].text === text) continue;
        result.push({
          id: `${runId}:${name}`, kind: context.isNewSession ? 'sessionContext' : 'systemReminder',
          placement: context.isNewSession ? 'sessionStart' : 'beforeCurrentUserMessage',
          content: [{ type: 'text', text }], source,
        });
      }
      return result;
    },
  };
}

export function chatMiddleware(store: HarnessStore, reader: LedgerReader, env: Env, scope: ChatScope, runId: string): Middleware[] {
  return [memoryMiddleware(store, reader), clockMiddleware(reader, env, scope, runId), ledgerMiddleware(reader, env, scope, runId)];
}
