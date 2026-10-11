import { assistLedgerForm, runTurn } from '../src/turn.ts';
import type { LedgerFacts, LedgerReader } from '../src/ports.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey } from './support.ts';

export type Entry = 'chat' | 'receipt' | 'expense';
const defaultEntry = (process.env.ENTRY ?? 'chat') as Entry;
export { defaultEntry as entry };
if (!['chat', 'receipt', 'expense'].includes(defaultEntry)) throw new Error('ENTRY must be chat, receipt or expense');

export interface ReceiptSample {
  facts: LedgerFacts;
  images: { mimeType: string; data: string }[];
  text: string;
  now: number;
  locale?: string;
  form?: Record<string, unknown>;
  usage?: (record: any) => void;
}

const TOOLS = { chat: 'propose_expense', receipt: 'propose_expense', expense: 'fill_expense_form' };

export async function readReceipt(sample: ReceiptSample, entry: Entry = defaultEntry) {
  const { facts } = sample;
  const ledger = facts.ledger;
  const calls: any[] = [];
  const texts: string[] = [];
  const drafts: any[] = [];
  const reader: LedgerReader = {
    ledgerFacts: async () => facts, activeLedgers: async () => [ledger], ledger: async () => ledger, profile: async () => ({ displayName: '小明' }),
    conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
    chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [],
  };
  const store = new MemoryStore('C1');
  const host = {
    store, fetch, reader, usage: sample.usage ?? (() => {}),
    emit: (e: any) => {
      if (e.type === 'receipt_draft' || e.type === 'expense_draft') drafts.push(e.draft);
      if (e.type !== 'message_end' || e.entry.message.role !== 'assistant') return;
      for (const block of e.entry.message.content) {
        if (block.type === 'toolCall') calls.push(block);
        if (block.type === 'text') texts.push(block.text);
      }
    },
  };
  const env = { now: sample.now, locale: sample.locale ?? 'zh-CN', timeZone: String(ledger.timeZone ?? 'Asia/Tokyo'), actorId: 'A1' };
  let result;
  if (entry === 'chat') {
    store.begin('R1', sample.text, undefined, sample.now);
    store.transcript[0].message.content = [...sample.images.map(image => ({ type: 'image', ...image })), { type: 'text', text: sample.text }];
    result = await runTurn(host, { runId: 'R1', conversationId: 'C1', scope: { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }, apiKey: requireKey(), env, recover: false, model }).result;
  } else {
    result = (await assistLedgerForm(host, { kind: entry, conversationId: 'RX1', knowsMe: true, history: [], model, apiKey: requireKey(), env, ledgerId: 'L1',
      form: entry === 'expense' ? sample.form ?? {} : null, text: entry === 'receipt' && sample.text !== '记这张小票' ? sample.text : '', images: sample.images }).result).result;
  }
  const proposals = calls.filter(call => call.name === TOOLS[entry]);
  const card = entry === 'chat' ? proposals.at(-1)?.arguments : drafts.at(-1);
  return { entry, result, calls, texts, card, proposals: proposals.length };
}
