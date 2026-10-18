import { graphemeCount } from '../../foundation.ts';
import type { JevAnswer, JevQuestion } from '../../jev.ts';
import { type GroupMessage, groupMessageText } from './context.ts';

export type GroupIntent = 'expense' | 'plan' | 'nearby' | 'decide' | 'question';

export const INTERVENTION = { minConfidence: 0.8, minLength: 4, agentQuietMs: 2 * 60 * 1000, earlierMessages: 10 };

export interface InterveneContext {
  agentParticipantId: string;
  now: number;
  lastAgentReplyAt: number | null;
  senderEnabled: boolean;
  senderCoolingDown: boolean;
  hourlyCapReached: boolean;
  jevBudgetExhausted: boolean;
}

const ACKNOWLEDGEMENTS: Record<string, string[]> = {
  en: ['ok', 'okay', 'k', 'yes', 'yeah', 'yep', 'yup', 'no', 'nope', 'sure', 'thanks', 'thank you', 'thx', 'ty', 'cool', 'nice', 'great', 'lol', 'lmao',
    'ha', 'got it', 'sounds good', 'alright', 'fine', 'np', 'ok thanks', 'see you', 'good night'],
  'zh-Hans': ['好', '好的', '好呀', '好哒', '好滴', '好耶', '嗯', '行', '可以', '收到', '没问题', '谢谢', '多谢', '谢谢啦', '哈', '知道了', '明白', '明白了', '对', '对的',
    '是的', '赞', '不错', '辛苦了', 'ok啦', '晚安'],
  ja: ['はい', 'うん', 'ええ', '了解', '了解です', 'りょ', 'りょうかい', 'おけ', 'オッケー', 'おk', 'ありがとう', 'ありがとうございます', 'どうも', 'なるほど', 'そうだね',
    'いいね', 'いいよ', '大丈夫', '笑', 'w', '草', 'たしかに', 'よろしく', 'お疲れ様', 'おつかれ', 'さすが', 'すごい', 'おやすみ'],
};

const EMOJI = /[\p{Extended_Pictographic}\p{Emoji_Modifier}\p{Regional_Indicator}‍️⃣]/gu;
const PUNCTUATION = /[\p{P}\p{Z}\s~～]+/gu;

const normalized = (text: string) => text.replace(EMOJI, '').replace(PUNCTUATION, ' ').trim().toLowerCase();

const repeats = (text: string, word: string) => text.length % word.length === 0 && word.repeat(text.length / word.length) === text;

export function isAcknowledgement(text: string): boolean {
  const value = normalized(text);
  const compact = value.replaceAll(' ', '');
  return compact !== '' && Object.values(ACKNOWLEDGEMENTS).some(words => words.some(word => value === word || repeats(compact, word.replaceAll(' ', ''))));
}

const MEDIA_ONLY = new Set(['location', 'liveLocation']);

export function shouldConsider(message: GroupMessage, context: InterveneContext): boolean {
  if (message.isAgent || message.senderParticipantId === context.agentParticipantId) return false;
  if (message.mentions?.includes(context.agentParticipantId)) return false;
  if (MEDIA_ONLY.has(message.kind) || message.kind === 'agentCard' || message.kind === 'poll') return false;
  const text = normalized(message.body).replaceAll(' ', '');
  if (graphemeCount(text) < INTERVENTION.minLength || isAcknowledgement(message.body)) return false;
  if (context.lastAgentReplyAt !== null && context.now - context.lastAgentReplyAt < INTERVENTION.agentQuietMs) return false;
  return context.senderEnabled && !context.senderCoolingDown && !context.hourlyCapReached && !context.jevBudgetExhausted;
}

const INTENT_CRITERIA: Record<GroupIntent | 'none', string> = {
  none: 'Nothing for the assistant to do: small talk, reactions, jokes, or something already settled',
  expense: 'Someone paid or will pay for something that could be recorded or split among the members',
  plan: 'The members are settling a time, place or itinerary for the trip',
  nearby: 'The members are looking for somewhere nearby to eat, drink, shop or visit',
  decide: 'Two or more members cannot agree on something to do together, such as where or what to eat, where to go or when to leave, and a quick group vote would settle it',
  question: 'The members ask a travel or expense question that a travel assistant could answer',
};

export function interventionQuestions(batch: GroupMessage[], earlier: GroupMessage[] = []):
  { state: string; questions: Record<'intent', JevQuestion> } {
  const lines = (messages: GroupMessage[]) => messages.map(m => `${m.isAgent ? 'Assistant' : m.senderName}: ${groupMessageText(m)}`);
  const context = earlier.slice(-INTERVENTION.earlierMessages);
  const state = [
    ...(context.length ? ['Earlier messages in the trip group chat:', ...lines(context), ''] : []),
    'New messages:',
    ...lines(batch),
  ].join('\n');
  return {
    state,
    questions: { intent: { type: 'choice', instructions: 'What help from the travel assistant do the new messages call for?', criteria: INTENT_CRITERIA } },
  };
}

export function pickIntent(answer: JevAnswer | undefined): GroupIntent | null {
  const choice = answer?.choice;
  if (!choice || choice === 'none' || !Object.hasOwn(INTENT_CRITERIA, choice)) return null;
  return (answer.confidence ?? 0) >= INTERVENTION.minConfidence ? choice as GroupIntent : null;
}
