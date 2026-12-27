import type { CapsuleStore } from '../../capsule.ts';
import { newEntityId } from '../../ids.ts';
import { isMessageLabel } from './context.ts';
import { pollPlacesOf, validatePoll } from './tools/poll.ts';

export type GroupPollInput = {
  question: string;
  multi: boolean;
  closesInMinutes: number;
  options: Array<{ text: string } | { place: { provider: 'google'; placeId: string } }>;
};

/** What a group turn posts to the group: Musubi's messages, its cards and polls, and places it adds to an existing poll. */
export type GroupReplyRow =
  | { id: string; kind: 'text'; body: string }
  | { id: string; kind: 'agentCard'; card: { kind: string; tool: string; payload: string; targetLedgerId: string | null } }
  | { id: string; kind: 'poll'; poll: GroupPollInput }
  | { id: string; kind: 'pollPlaces'; placeIds: string[] };

const PLACE_STAND_IN: Record<string, string> = { zh: '这家', ja: 'このお店' };

type PlaceNames = { scrub: (text: string) => string; mentions: (text: string) => boolean };

// Place names come from Google Places, whose terms forbid keeping them: the group sees them on the poll card, fetched live, never in stored text.
function placeNames(names: string[], locale: string): PlaceNames {
  const standIn = PLACE_STAND_IN[locale.split('-')[0]!] ?? 'this place';
  const forms = [...new Set(names.flatMap(name => [name.trim(), name.normalize('NFKC').trim()]).filter(Boolean))].sort((a, b) => b.length - a.length);
  const patterns = forms.map(name => new RegExp(name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'giu'));
  return {
    scrub: text => patterns.reduce((out, pattern) => out.replace(pattern, standIn), text),
    mentions: text => patterns.some(pattern => text.search(pattern) >= 0),
  };
}

function scrubJson(value: unknown, names: PlaceNames): unknown {
  if (typeof value === 'string') return names.scrub(value);
  if (Array.isArray(value)) return value.map(item => scrubJson(item, names));
  if (value && typeof value === 'object') return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, scrubJson(item, names)]));
  return value;
}

/** A poll the model proposed, with only places it actually found and no place names; undefined when nothing valid is left. */
function pollInput(argumentsText: string, found: Set<string>, names: PlaceNames): GroupPollInput | undefined {
  const args = validatePoll(JSON.parse(argumentsText)) as { question: string; multi: boolean; closesInMinutes: number; options: Array<{ text?: string; placeId?: string }> };
  const options = args.options.flatMap((option): GroupPollInput['options'] => {
    if (option.text) return names.mentions(option.text) ? [] : [{ text: option.text }];
    return option.placeId && found.has(option.placeId) ? [{ place: { provider: 'google', placeId: option.placeId } }] : [];
  });
  const question = names.scrub(args.question).trim();
  if (!question || options.length < 2) return undefined;
  return { question, multi: args.multi, closesInMinutes: args.closesInMinutes, options };
}

type Block = { type: string; text?: string; id?: string };

/** The rows one group run posts, in the order the model wrote them. */
export function groupReply(store: CapsuleStore, runId: string, locale = 'en'): GroupReplyRow[] {
  const places = pollPlacesOf(store, runId);
  const found = new Set(places.map(place => place.placeId));
  const names = placeNames(places.map(place => place.name), locale);
  const proposals = new Map(store.ops.flatMap(op => (op.op === 'commitToolExecution' && op.proposalId && 'kind' in op.commit.outcome
    ? [[`${op.commit.assistantMessageId}|${op.commit.toolCallId}`, { id: op.proposalId, commit: op.commit, outcome: op.commit.outcome }] as const]
    : [])));
  return store.transcript.filter(entry => entry.runId === runId && entry.message.role === 'assistant').flatMap(entry => {
    const content = entry.message.content as Block[];
    const text = content.filter(block => block.type === 'text').map(block => block.text ?? '').join('');
    const texts = text.split('<next/>').map(part => part.trim()).filter(part => part && !isMessageLabel(part))
      .map((body): GroupReplyRow => ({ id: newEntityId(), kind: 'text', body: names.scrub(body) }));
    const cards = content.filter(block => block.type === 'toolCall').flatMap((block): GroupReplyRow[] => {
      const proposal = proposals.get(`${entry.id}|${block.id}`);
      if (!proposal) return [];
      if (proposal.outcome.kind === 'poll') {
        const poll = pollInput(proposal.commit.arguments, found, names);
        return poll ? [{ id: proposal.id, kind: 'poll', poll }] : [];
      }
      if (proposal.outcome.kind === 'pollPlaces') {
        const ids = (JSON.parse(proposal.commit.arguments) as { placeIds: string[] }).placeIds.filter(id => found.has(id));
        return ids.length ? [{ id: proposal.id, kind: 'pollPlaces', placeIds: ids }] : [];
      }
      const payload = places.length ? JSON.stringify(scrubJson(JSON.parse(proposal.commit.arguments), names)) : proposal.commit.arguments;
      return [{ id: proposal.id, kind: 'agentCard', card: { kind: proposal.outcome.kind, tool: proposal.commit.name, payload, targetLedgerId: proposal.outcome.targetLedgerId ?? null } }];
    });
    return [...texts, ...cards];
  });
}
