import type { HarnessStore, LedgerReader, SealRequest } from '../../src/ports.ts';

export function replayReader(ports: Record<string, any>): LedgerReader {
  const need = (map: Record<string, any>, key: string, label: string) => {
    if (!(key in map)) throw new Error(`unrecorded ${label} ${key}`);
    return map[key];
  };
  return {
    ledgerFacts: async id => (ports.ledgerFacts[id] ? { plans: [], ...ports.ledgerFacts[id] } : null),
    activeLedgers: async () => ports.activeLedgers,
    ledger: async id => ports.ledgers[id] ?? null,
    profile: async () => ports.profile ?? null,
    conversation: async id => ports.conversations[id] ?? null,
    pendingReceiptIds: async id => ports.pendingReceiptIds[id] ?? [],
    receipt: async (receiptId, conversationId, ledgerId) => need(ports.receipts, `${receiptId}|${conversationId}|${ledgerId}`, 'receipt') ?? null,
    chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async (conversationId, until) => need(ports.referenceMessages, `${conversationId}|${until}`, 'reference'),
    proposalCards: async id => ports.proposalCards[id] ?? [],
  };
}


export function replayStore(call: Record<string, any>, sealed: SealRequest[]): HarnessStore {
  const unsupported = async (): Promise<never> => { throw new Error('not recorded'); };
  return {
    loadContext: async () => call.loadContext,
    messages: async (conversationId, ids) => {
      const all: any[] = call.ports.messages[conversationId];
      return ids.map(id => all.find(entry => entry.id === id));
    },
    compactionState: async () => call.compaction.state,
    sealContext: async request => { sealed.push(request); },
    checkpoint: unsupported, commitToolExecution: unsupported, pendingCalls: unsupported, memories: unsupported, queueMemoryJob: unsupported,
    nextMemoryJob: unsupported, completeMemoryJob: unsupported, failMemoryJob: unsupported, skipMemoryJob: unsupported,
  };
}
