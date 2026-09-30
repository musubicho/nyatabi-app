import { foundationJSON } from '../foundation.ts';

export const planFormTool = {
  name: "fill_plan_form",
  label: "填写行程表单",
  description: "填写当前这一项行程草稿的完整字段，保留用户已有填写内容。不会保存行程。",
  resultText: "草稿已准备好，用户确认后才会保存。",
};

export interface PlanTrip {
  startsOn?: string | null;
  endsOn?: string | null;
  timeZone?: string | null;
}

export function planFormPrompt(date: string, trip: PlanTrip = {}): string {
  const range = trip.startsOn && trip.endsOn ? `这趟旅行是 ${trip.startsOn} 到 ${trip.endsOn}。` : '';
  const zone = trip.timeZone ? `默认时区 ${trip.timeZone}，和默认时区相同时不要填 timeZone。` : '';
  return `你是行程表单的填写助手，只处理当前这一项尚未保存的行程（一个航班、一次入住、一顿饭或一个景点）。
用户用一句话、截图（机票、酒店确认单、预约记录）或修改要求描述时，通过 fill_plan_form 填写表单；修改时保留未提及的现有字段。
工具只填写草稿，要由用户确认后才会保存。不要声称已经保存，不要记账或处理别的行程。
时间写当地时间：日期 yyyy-MM-dd，时刻 HH:mm。航班、火车跨时区时，出发用出发地时区 timeZone，到达用到达地时区 endTimeZone，都用 IANA 名称。
住宿：startDate/startTime 是入住，endDate/endTime 是退房。交通：place 是出发地，endPlace 是到达地。航班号、座位、订单号写进 confirmation。
${range}${zone}截图里看不清或没有的信息不要编造。当前日期：${date}。
回复简短，用中文说明填写结果或询问缺少的信息。`;
}

export interface PlanFormDraft {
  kind: string;
  title: string;
  [key: string]: unknown;
}

export function planFormInput(draft: PlanFormDraft, text: string): string {
  return `当前表单（以此为准，可能经过手动修改）：\n${foundationJSON(draft, { sortedKeys: false })}\n\n用户要求：\n${text}`;
}
