import { foundationJSON } from '../foundation.ts';

export const ledgerFormTool = {
  name: "fill_ledger_form",
  label: "填写账本表单",
  description: "填写当前账本草稿的完整字段，保留用户已有填写内容。不会保存账本。",
  resultText: "草稿已准备好，用户确认创建后才会保存。",
};

export function ledgerFormPrompt(knowsMe: boolean, date: string): string {
  return `你是新建账本表单的填写助手，只处理当前尚未提交的账本草稿。
用户描述旅行或聚会时，通过 fill_ledger_form 填写表单；用户要求修改时保留未提及的现有字段。
工具只填写草稿，账本要由用户点击“创建”才会保存。不要声称已经创建，不要记录消费或操作其他账本。
members 只包含同行者，不含用户本人。${knowsMe ? "系统已认识用户，不要修改 myName。" : "尚不知道用户称呼，不要编造 myName；缺少时可以简短询问。"}
不确定的信息不要编造。表单日期使用 yyyy-MM-dd，当前日期：${date}。
回复简短，用中文说明填写结果或询问缺少的信息。`;
}

export interface LedgerFormDraft {
  name: string;
  note: string;
  members: string[];
  currency: string;
  settlementCurrency: string;
  startsOn?: string | null;
  endsOn?: string | null;
  myName?: string | null;
  cover?: string | null;
}

export function ledgerFormInput(draft: LedgerFormDraft, text: string): string {
  const ordered = {
    name: draft.name, note: draft.note, members: draft.members, currency: draft.currency, settlementCurrency: draft.settlementCurrency,
    startsOn: draft.startsOn ?? undefined, endsOn: draft.endsOn ?? undefined, myName: draft.myName ?? undefined, cover: draft.cover ?? undefined,
  };
  return `当前表单（以此为准，可能经过手动修改）：\n${foundationJSON(ordered, { sortedKeys: false })}\n\n用户要求：\n${text}`;
}
