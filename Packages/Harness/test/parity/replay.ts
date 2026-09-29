import type { LedgerReader } from '../../src/ports.ts';

export function replayReader(ports: Record<string, any>): LedgerReader {
  const need = (map: Record<string, any>, key: string, label: string) => {
    if (!(key in map)) throw new Error(`unrecorded ${label} ${key}`);
    return map[key];
  };
  return {
    ledgerFacts: async id => ports.ledgerFacts[id] ?? null,
    activeLedgers: async () => ports.activeLedgers,
    ledger: async id => ports.ledgers[id] ?? null,
    profile: async () => ports.profile ?? null,
    conversation: async id => ports.conversations[id] ?? null,
    pendingReceiptIds: async id => ports.pendingReceiptIds[id] ?? [],
    receipt: async (receiptId, conversationId, ledgerId) => need(ports.receipts, `${receiptId}|${conversationId}|${ledgerId}`, 'receipt') ?? null,
    referenceMessages: async (conversationId, until) => need(ports.referenceMessages, `${conversationId}|${until}`, 'reference'),
    proposalCards: async id => ports.proposalCards[id] ?? [],
  };
}
