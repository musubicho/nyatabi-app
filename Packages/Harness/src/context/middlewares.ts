import { formatISO8601 } from '../format.ts';
import { graphemeCount } from '../foundation.ts';
import { homeText, ledgerScopeText, proposalCardsText } from '../ledger/context.ts';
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

export function clockMiddleware(env: Env): Middleware {
  return {
    id: 'session',
    async collect(context) {
      if (!context.isNewSession) return [];
      const text = `Session 开始时间：${formatISO8601(env.now, env.timeZone)}；时区：${env.timeZone}。这不是后续轮次的当前时间。`;
      return [{ id: 'clock', kind: 'sessionContext', placement: 'sessionStart', content: [{ type: 'text', text }], source: 'harness.clock' }];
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
      const state = scope.kind === 'ledger'
        ? await ledgerScopeText(reader, env, scope.ledgerId!, context.conversationId)
        : await homeText(reader, env, scope.defaultTargetId);
      const text = `${state}\n现有记账卡片状态：\n${await proposalCardsText(reader, context.conversationId)}`;
      const previous = context.previousContributions.findLast(c => c.source === 'ledger-state');
      if (previous && previous.content.length === 1 && previous.content[0].type === 'text' && previous.content[0].text === text) return [];
      return [{
        id: runId, kind: context.isNewSession ? 'sessionContext' : 'systemReminder',
        placement: context.isNewSession ? 'sessionStart' : 'beforeCurrentUserMessage',
        content: [{ type: 'text', text }], source: 'ledger-state',
      }];
    },
  };
}

export function chatMiddleware(store: HarnessStore, reader: LedgerReader, env: Env, scope: ChatScope, runId: string): Middleware[] {
  return [memoryMiddleware(store, reader), clockMiddleware(env), ledgerMiddleware(reader, env, scope, runId)];
}
