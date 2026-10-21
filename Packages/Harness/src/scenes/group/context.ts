import type { CapsuleSnapshot } from '../../capsule.ts';
import { localTime } from '../../context/tags.ts';
import { CARD_KIND, cardSummary } from '../../ledger/context.ts';
import type { LedgerFacts, Memory, ProposalCard } from '../../ports.ts';

export const GROUP_HISTORY_LIMIT = 50;

export interface GroupMessage {
  id: string;
  senderParticipantId: string;
  senderName: string;
  kind: string;
  body: string;
  mentions?: string[];
  location?: { name?: string | null } | null;
  card?: { kind: string; state: string | null; payload: unknown } | null;
  invokedBy?: string | null;
  poll?: GroupPollSummary | null;
  createdAt: number;
  isAgent: boolean;
}

export interface GroupPollSummary {
  question: string;
  status: 'open' | 'closed';
  options: Array<{ id: string; text?: string; placeId?: string; pointName?: string }>;
  votes: Record<string, string[]>;
  winner?: string | null;
}

export interface GroupTranscriptOptions {
  runId: string;
  triggerId: string;
  timeZone: string;
  limit?: number;
  names?: Map<string, string>;
  request?: string;
}

type Entry = CapsuleSnapshot['transcript'][number];
type Run = CapsuleSnapshot['runs'][number];

const CARD_LABEL = new RegExp(`^\\[Card: (?:${Object.values(CARD_KIND).join('|')}), (?:pending|accepted|dismissed)\\](?: [^\\n]*)?$`);
const MEDIA_LABEL = /^\[(?:Card|Image|Location(?:: [^\]\n]+)?|Live location)\]$/;
const POLL_LABEL = /^\[Poll(?: [^\]\n]+)?\](?: [^\n]*)?$/;

export const isMessageLabel = (text: string) => CARD_LABEL.test(text.trim()) || MEDIA_LABEL.test(text.trim()) || POLL_LABEL.test(text.trim());

const payloadText = (payload: unknown) => (typeof payload === 'string' ? payload : JSON.stringify(payload ?? null));

function pollText(id: string, poll: GroupPollSummary, names: Map<string, string>): string {
  const options = poll.options.map(option => {
    const voters = (poll.votes[option.id] ?? []).map(person => names.get(person) ?? person);
    const label = option.text ? `${option.text}${option.pointName ? ` (at ${option.pointName})` : ''}` : `place ${option.placeId}`;
    return `${option.id} ${label}: ${voters.length ? voters.join(', ') : 'no votes'}${poll.winner === option.id ? ' (winner)' : ''}`;
  });
  return [`[Poll ${id}, ${poll.status}] ${poll.question}`, ...options].join(' | ');
}

export function groupMessageText(message: GroupMessage, names: Map<string, string> = new Map()): string {
  const body = message.body.trim();
  switch (message.kind) {
    case 'image': return body ? `[Image] ${body}` : '[Image]';
    case 'location': return message.location?.name ? `[Location: ${message.location.name}]` : '[Location]';
    case 'liveLocation': return '[Live location]';
    case 'agentCard': {
      const card = message.card;
      if (!card) return '[Card]';
      const summary = cardSummary(card.kind, payloadText(card.payload));
      return `[Card: ${CARD_KIND[card.kind] ?? card.kind}, ${card.state ?? 'pending'}]${summary ? ` ${summary}` : ''}`;
    }
    case 'poll': return message.poll ? pollText(message.id, message.poll, names) : '[Poll]';
    case 'weatherCard': return `[Weather notice${message.card?.state ? `, ${message.card.state}` : ''}] ${body}`;
    default: return body;
  }
}

const clock = (ms: number, timeZone: string) => localTime(ms, timeZone).replace(/ \S+$/, '');

function groupWindow(messages: GroupMessage[], options: GroupTranscriptOptions) {
  const index = messages.findIndex(message => message.id === options.triggerId);
  const trigger = messages[index];
  if (!trigger || trigger.isAgent) throw new Error('The trigger must be a member message in the list');
  const limit = options.limit ?? GROUP_HISTORY_LIMIT;
  return { trigger, earlier: messages.slice(Math.max(0, index - limit), index) };
}

const isAgentCard = (message: GroupMessage) => message.isAgent && message.kind === 'agentCard';

export function groupCards(messages: GroupMessage[], options: GroupTranscriptOptions, facts: LedgerFacts): ProposalCard[] {
  const names = new Map(facts.participants.map(participant => [String(participant.id), String(participant.name)]));
  return groupWindow(messages, options).earlier.flatMap(message => {
    if (!isAgentCard(message) || !message.card) return [];
    const { kind, state, payload } = message.card;
    const requestedBy = message.invokedBy ? names.get(message.invokedBy) ?? null : null;
    return [{ id: message.id, kind, targetLedgerName: null, state, payload: payloadText(payload), requestedBy }];
  });
}

export function groupTranscript(messages: GroupMessage[], options: GroupTranscriptOptions): { transcript: Entry[]; run: Run } {
  const { trigger, earlier } = groupWindow(messages, options);
  const transcript: Entry[] = [];
  const append = (id: string, message: Entry['message']) =>
    transcript.push({ id, sequence: transcript.length + 1, runId: id === trigger.id ? options.runId : null, source: null, message });
  for (const message of [...earlier, trigger]) {
    if (isAgentCard(message)) continue;
    const text = groupMessageText(message, options.names);
    if (message.isAgent) {
      const last = transcript.at(-1)?.message;
      if (last?.role === 'assistant') last.content[0].text += `\n<next/>\n${text}`;
      else append(message.id, { role: 'assistant', content: [{ type: 'text', text }] });
      continue;
    }
    const asked = message === trigger && options.request ? `\n<request>${options.request}</request>` : '';
    const line = `${message.senderName} (${clock(message.createdAt, options.timeZone)}): ${text}${asked}`;
    append(message.id, message === trigger
      ? { role: 'user', content: [{ type: 'text', text: line }], timestamp: message.createdAt }
      : { role: 'user', content: [{ type: 'text', text: line }] });
  }
  return { transcript, run: { id: options.runId, userMessageId: trigger.id, status: 'running', createdAt: trigger.createdAt } };
}

export interface GroupCapsuleInput extends GroupTranscriptOptions {
  conversationId: string;
  facts: LedgerFacts;
  messages: GroupMessage[];
  memories: Memory[];
  profile?: { displayName: string } | null;
}

export function groupCapsule(input: GroupCapsuleInput): CapsuleSnapshot {
  const names = input.names ?? new Map(input.facts.participants.map(participant => [String(participant.id), String(participant.name)]));
  const { transcript, run } = groupTranscript(input.messages, { ...input, names });
  const ledgerId = String(input.facts.ledger.id);
  return {
    conversationId: input.conversationId,
    runs: [run],
    transcript,
    sessions: [], requests: [], executions: [],
    memories: input.memories.filter(m => m.ledgerId === ledgerId && m.subjectParticipantId !== null),
    reader: {
      ledgers: { [ledgerId]: input.facts.ledger },
      facts: { [ledgerId]: input.facts },
      activeLedgers: [],
      profile: input.profile ?? null,
      conversations: { [input.conversationId]: { id: input.conversationId, scope: 'ledger', ledgerId, referenceConversationId: null, referenceUntil: null } },
      references: [],
      cards: groupCards(input.messages, input, input.facts),
    },
  };
}
