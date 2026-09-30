import { formatMoney, formatMonthDayTime, parseStoredDate } from '../format.ts';
import { graphemeCount } from '../foundation.ts';
import type { Env, LedgerFacts, LedgerReader, Row } from '../ports.ts';
import { activity, categories, liveParticipants, lodging, myParticipantId, settlement } from './facts.ts';
import { plansText, tripPhase } from './trip.ts';

export class ProposalError extends Error {}

const PRESETS = ['餐饮', '饮品', '便利店', '酒水', '甜品', '外卖', '买菜', '日用', '交通', '机票', '打车', '自驾', '住宿', '门票', '签证保险', '购物', '手信', '娱乐', '医疗', '通讯', '订阅', '房租', '水电'];

function dateRange(ledger: Row): string | null {
  const start = ledger.startsOn as string | null;
  const end = ledger.endsOn as string | null;
  if (start != null && end != null) return `${start} 至 ${end}`;
  if (start != null) return `${start} 起`;
  if (end != null) return `至 ${end}`;
  return null;
}

export interface LedgerSections {
  overview: string;
  money: string;
  plans: string | null;
}

function overviewText(facts: LedgerFacts, env: Env): string {
  const participants = liveParticipants(facts);
  const me = myParticipantId(facts, env.actorId);
  const myName = participants.find(p => p.id === me)?.name as string | undefined;
  const used = categories(facts);
  const lines: string[] = [];
  lines.push(`账本名称：${facts.ledger.name}`);
  if (myName !== undefined) lines.push(`正在和你对话的用户是成员「${myName}」，用户说的「我」指这个成员。`);
  lines.push(`可用分类：${[...used, ...PRESETS.filter(name => !used.includes(name))].join('、')}`);
  lines.push('');
  lines.push('成员：' + participants.map(p => p.name).join('、'));
  lines.push(`默认币种：${facts.ledger.defaultCurrency}；结算币种：${settlement(facts).currency}`);
  lines.push('汇率：' + (facts.exchangeRates.length === 0 ? '未设置' : facts.exchangeRates.map(r => `1 ${r.currency} = ${r.rate} ${settlement(facts).currency}`).join('；')));
  if (facts.ledger.timeZone != null) lines.push(`行程时区：${facts.ledger.timeZone}`);
  return lines.join('\n');
}

function moneyText(facts: LedgerFacts, env: Env): string {
  const summary = settlement(facts);
  const lines: string[] = [];
  const money = (minor: bigint, currency: string) => formatMoney(minor, currency, env.locale);
  lines.push(`各成员净余额，已折算为 ${summary.currency}（正数为应收，负数为应付）：`);
  for (const row of summary.rows) lines.push(`- ${row.participantName}: ${money(row.netMinor, summary.currency)}`);
  const name = (id: string) => summary.rows.find(r => r.participantId === id)?.participantName ?? '';
  if (summary.transfers.length) {
    lines.push('建议的结清方式（转账次数最少）：');
    for (const t of summary.transfers) lines.push(`- ${name(t.from)} 转给 ${name(t.to)} ${money(t.minor, summary.currency)}`);
  }
  if (summary.missingRates.length) lines.push(`注意：缺少 ${summary.missingRates.join('、')} 汇率，这些币种的金额未计入上面的余额。`);
  lines.push('');
  const rows = activity(facts);
  if (tripPhase(facts.ledger, env.now, env.timeZone)?.kind === 'before') {
    const totals = new Map<string, bigint>();
    for (const row of rows) totals.set(row.currency, (totals.get(row.currency) ?? 0n) + row.totalMinor);
    lines.push(rows.length ? `已记 ${rows.length} 笔，共 ${[...totals].map(([currency, minor]) => money(minor, currency)).join('、')}` : '还没有记账。');
  } else {
    lines.push('最近消费（最新在前，最多 20 笔）：');
    for (const row of rows.slice(0, 20)) {
      const when = formatMonthDayTime(parseStoredDate(row.occurredAt), row.timeZone ?? env.timeZone, env.timeZone);
      let line = `- ${when} ${row.merchant} ${money(row.totalMinor, row.currency)}，${row.payerNames} 支付，${row.consumerCount} 人承担`;
      if (row.placeName != null) {
        line += `，地点：${[row.placeName, row.placeBranch].filter(v => v != null).join(' ')}` + (row.placeAddress != null ? ` · ${row.placeAddress}` : '');
      }
      lines.push(line);
    }
  }
  const stays = lodging(facts);
  if (stays.length) {
    lines.push('');
    lines.push('住宿：');
    for (const stay of stays) {
      const place = [stay.name, stay.branch].filter(v => v != null).join(' ');
      const at = (value: string) => formatMonthDayTime(parseStoredDate(value), env.timeZone, env.timeZone);
      lines.push(`- ${place}，${at(stay.startAt)} ~ ${at(stay.endAt)}`);
    }
  }
  return lines.join('\n');
}

async function receiptsText(reader: LedgerReader, conversationId: string): Promise<string | null> {
  const receipts = await reader.pendingReceiptIds(conversationId);
  if (!receipts.length) return null;
  return '本对话尚未入账的小票编号（最新在前）：' + receipts.join('、')
    + '\n根据对应小票生成消费时，将编号填入 receipt_id；用户补充分摊说明后仍关联原小票。无明确分摊要求时全员均摊、小票未注明付款人时用当前成员，直接生成待确认卡片。';
}

export async function ledgerExtras(reader: LedgerReader, conversationId: string): Promise<string> {
  const conversation = await reader.conversation(conversationId);
  const ledger = conversation?.ledgerId != null ? await reader.ledger(conversation.ledgerId as string) : null;
  const lines: string[] = [];
  if (ledger?.note != null) lines.push(`账本描述：${ledger.note}`);
  const dates = ledger ? dateRange(ledger) : null;
  if (dates) lines.push(`行程日期：${dates}`);
  const reference = conversation?.referenceConversationId as string | null | undefined;
  const until = conversation?.referenceUntil as string | null | undefined;
  if (reference != null && until != null) {
    const excerpt = referenceExcerpt(await reader.referenceMessages(reference, until));
    if (excerpt) {
      lines.push('');
      lines.push('以下是被引用的对话（这本账是在那里建立的），只读，仅供参考：');
      lines.push(excerpt);
    }
  }
  return lines.join('\n');
}

function referenceExcerpt(messages: { role: string; text: string }[]): string | null {
  const kept: string[] = [];
  let used = 0;
  for (const message of messages) {
    const line = `${message.role === 'user' ? '用户' : '助手'}：${message.text}`;
    const cost = graphemeCount(line) + (kept.length ? 1 : 0);
    if (used + cost > 4000) {
      if (!kept.length) {
        const graphemes = [...new Intl.Segmenter(undefined, { granularity: 'grapheme' }).segment(line)].map(s => s.segment);
        kept.push('…' + graphemes.slice(-3999).join(''));
      }
      break;
    }
    kept.push(line);
    used += cost;
  }
  return kept.length ? kept.reverse().join('\n') : null;
}

export async function ledgerSections(reader: LedgerReader, env: Env, ledgerId: string, conversationId: string): Promise<LedgerSections> {
  const facts = await reader.ledgerFacts(ledgerId);
  if (!facts || facts.ledger.deletedAt != null) throw new ProposalError('目标账本已删除或已完成');
  const extras = await ledgerExtras(reader, conversationId);
  const receipts = await receiptsText(reader, conversationId);
  const overview = overviewText(facts, env);
  const money = moneyText(facts, env);
  return {
    overview: extras ? `${overview}\n\n${extras}` : overview,
    money: receipts ? `${money}\n\n${receipts}` : money,
    plans: plansText(facts, env),
  };
}

export async function homeText(reader: LedgerReader, env: Env): Promise<string> {
  const lines: string[] = [];
  const profile = await reader.profile();
  if (profile) lines.push(`正在和你对话的用户是「${profile.displayName}」，用户说的「我」指这个人。`);
  else lines.push('还不知道用户叫什么。用户要建账本时，先问一句怎么称呼，把回答填进 propose_ledger 的 myName。');
  lines.push('这里是首屏对话，能看到所有进行中的账本。用户要开始一段新的旅行或聚会时，调用 propose_ledger 生成新建账本卡片，members 只写同行的人，不含用户自己；卡片出现后不要声称已经建好。');
  lines.push('');
  const ledgers = await reader.activeLedgers();
  if (!ledgers.length) lines.push('还没有进行中的账本。');
  else {
    lines.push('进行中的账本：');
    for (const ledger of ledgers) {
      const facts = await reader.ledgerFacts(ledger.id as string);
      if (facts) lines.push(ledgerSummary(facts, env));
    }
  }
  return lines.join('\n');
}

function ledgerSummary(facts: LedgerFacts, env: Env): string {
  const ledger = facts.ledger;
  let line = `- ${ledger.name}`;
  const dates = dateRange(ledger);
  if (dates) line += `（${dates}）`;
  line += `：成员 ${liveParticipants(facts).map(p => p.name).join('、')}；记账 ${ledger.defaultCurrency}，结算 ${ledger.settlementCurrency}`;
  const me = myParticipantId(facts, env.actorId);
  const summary = settlement(facts);
  const net = summary.rows.find(row => row.participantId === me)?.netMinor;
  if (net !== undefined && net !== 0n) {
    line += `；我${net > 0n ? '应收' : '应付'} ${formatMoney(net < 0n ? -net : net, summary.currency, env.locale)}`;
  }
  if (ledger.note != null) line += `；描述：${ledger.note}`;
  return line;
}

const CARD_KIND: Record<string, string> = { proposal: '记账', repayment: '还款', planProposal: '行程', ledgerProposal: '新建账本' };
const CARD_STATE: Record<string, string> = { pending: '待确认', accepted: '已确认', dismissed: '已忽略' };

function cardSummary(kind: string, payload: string | null): string | null {
  let value: Record<string, unknown>;
  try { value = JSON.parse(payload ?? ''); } catch { return null; }
  const text = (key: string) => (typeof value[key] === 'string' ? value[key] as string : '');
  switch (kind) {
    case 'proposal': return `${text('merchant')} ${text('amount')} ${text('currency')}`.trim();
    case 'repayment': return `${text('from')} → ${text('to')} ${text('amount')} ${text('currency')}`.trim();
    case 'planProposal': return Array.isArray(value.plans) ? value.plans.map(plan => (plan as { title?: unknown }).title).filter(t => typeof t === 'string').join('、') : null;
    case 'ledgerProposal': return [text('name'), text('startsOn') && text('endsOn') ? `${text('startsOn')} 至 ${text('endsOn')}` : ''].filter(Boolean).join('，');
    default: return null;
  }
}

export async function proposalCardsText(reader: LedgerReader, conversationId: string): Promise<string | null> {
  const cards = await reader.proposalCards(conversationId);
  if (!cards.length) return null;
  return ['本对话的卡片：', ...cards.map(card => {
    const label = [CARD_KIND[card.kind] ?? card.kind, CARD_STATE[card.state ?? 'pending'] ?? card.state].join('，')
      + (card.targetLedgerName != null ? `；账本：${card.targetLedgerName}` : '');
    const summary = cardSummary(card.kind, card.payload);
    return `- 卡片 ${card.id}（${label}）${summary ? `：${summary}` : ''}`;
  })].join('\n');
}
