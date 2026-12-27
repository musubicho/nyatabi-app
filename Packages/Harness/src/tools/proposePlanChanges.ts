import type { ToolDefinition } from './support/types.ts';
import { trimSwift } from '../foundation.ts';
import type { LedgerFacts } from '../ports.ts';
import { isLedgerDay } from './support/dates.ts';
import { text } from './support/schema.ts';
import { PLACE_REF_SEE, placeRefSchema } from './support/turnPlaces.ts';
import type { SceneTool } from './support/sceneTool.ts';
import { type Json, TIME, fail, findPlan, malformed, object, optionalString, planNotFound, string } from './support/parse.ts';

export const PLAN_CHANGE_ACTIONS = ['reschedule', 'cancel', 'restore', 'edit_note', 'relocate', 'add_alternative', 'swap_alternative'];
const ALTERNATIVE_LIMIT = 3;

export const planChangesSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['changes'],
  properties: {
    changes: {
      type: 'array',
      minItems: 1,
      maxItems: 8,
      description: 'Changes to existing plans, one per plan.',
      items: {
        type: 'object',
        additionalProperties: false,
        required: ['plan', 'action'],
        properties: {
          plan: text('Title of an existing plan, as written in <plans>.'),
          date: text('Current start date yyyy-MM-dd of that plan; only when two plans share the title.'),
          action: { type: 'string', enum: PLAN_CHANGE_ACTIONS, description: 'restore only applies to canceled plans.' },
          startDate: text('New start date yyyy-MM-dd (reschedule).'),
          startTime: text('New start time HH:mm, local time (reschedule).'),
          endDate: text('New end date yyyy-MM-dd (reschedule).'),
          endTime: text('New end time HH:mm, local time (reschedule).'),
          note: text('New note; an empty string clears it (edit_note). For add_alternative, when to use the backup, e.g. "if it rains".'),
          place: {
            type: 'object',
            additionalProperties: false,
            required: ['name', 'area'],
            description: 'Where the plan or backup is (relocate, add_alternative).',
            properties: {
              name: text('Place name without the branch, e.g. "Nijo Castle", "Ichiran".'),
              branch: text('Branch of a chain, e.g. "Dotonbori".'),
              address: text('Street address when a search or the user gave one.'),
              area: text('City or district, e.g. "Kyoto", "天涯区".'),
              ref: placeRefSchema,
            },
          },
          title: text('Title of the backup (add_alternative).'),
          kind: { type: 'string', enum: ['flight', 'train', 'bus', 'lodging', 'meal', 'sight', 'other'], description: 'Kind of the backup; defaults to the plan\'s kind (add_alternative).' },
          alternative: text('Title of an existing backup listed under the plan in <plans> (swap_alternative).'),
        },
      },
    },
  },
} as const;

const planChangesInstructions = `Combine requested changes into one card. relocate is the only way to set or fix a plan's place, never edit_note; for a chain, put the branch and the street address in place, or the map can pick the wrong shop. Copy titles from <plans>, with date for duplicate titles. reschedule takes only the changed fields; moving just the start date keeps a multi-day plan's length. add_alternative attaches a backup without changing the plan (times only when the backup runs at another time); swap_alternative puts a listed backup in the plan's place and keeps the old plan as a backup. ${PLACE_REF_SEE}`;

export const proposePlanChangesDefinition: ToolDefinition = {
  name: 'propose_plan_changes',
  execution: 'either',
  label: "改行程卡片",
  description: 'Put 1 to 8 changes to existing plans on one pending card; the user picks which to apply.',
  parameters: planChangesSchema,
  instructions: planChangesInstructions,
};

function validatePlanChanges(args: Json, facts: LedgerFacts | null): void {
  const changes = Array.isArray(args.changes) ? args.changes.map(object) : malformed();
  if (changes.length < 1 || changes.length > 8) fail('一张改行程卡片放 1 到 8 处改动');
  const plans = facts?.plans ?? [];
  const start = facts?.ledger.startsOn as string | null | undefined;
  const end = facts?.ledger.endsOn as string | null | undefined;
  const seen = new Set<string>();
  for (const change of changes) {
    const title = trimSwift(string(change, 'plan'), 'whitespacesAndNewlines');
    const action = string(change, 'action');
    if (!PLAN_CHANGE_ACTIONS.includes(action)) fail(`改动类型无效：${action}`);
    const date = optionalString(change, 'date');
    if (date !== undefined && !isLedgerDay(date)) fail(`日期无效：${date}`);
    const matches = findPlan(plans, title, date).filter(plan => (plan.canceledAt != null) === (action === 'restore'));
    if (!matches.length) {
      if (action === 'restore') fail(`没有已取消的行程「${title}」`);
      planNotFound(title, plans.filter(plan => plan.canceledAt == null));
    }
    if (matches.length > 1) fail(`有 ${matches.length} 个「${title}」，请用 date 写明是哪一天的`);
    const plan = matches[0];
    if (seen.has(plan.id as string)) fail(`「${title}」在卡片里重复了`);
    seen.add(plan.id as string);
    if (action === 'edit_note') string(change, 'note');
    if (action === 'relocate' && !trimSwift(string(object(change.place), 'name'), 'whitespacesAndNewlines')) fail(`「${title}」的新地点不能为空`);
    const backups = (facts?.alternatives ?? []).filter(row => row.planId === plan.id && row.deletedAt == null);
    if (action === 'add_alternative') {
      if (!trimSwift(optionalString(change, 'title') ?? '', 'whitespacesAndNewlines')) fail(`「${title}」的备选要写标题`);
      if (backups.length >= ALTERNATIVE_LIMIT) fail(`「${title}」已经有 ${ALTERNATIVE_LIMIT} 个备选了`);
      for (const time of [optionalString(change, 'startTime'), optionalString(change, 'endTime')]) if (time !== undefined && !TIME.test(time)) fail(`时刻无效：${time}`);
      continue;
    }
    if (action === 'swap_alternative') {
      const wanted = trimSwift(optionalString(change, 'alternative') ?? '', 'whitespacesAndNewlines');
      if (!backups.some(row => String(row.title).trim().toLowerCase() === wanted.toLowerCase())) fail(`「${title}」没有叫「${wanted}」的备选`);
      continue;
    }
    if (action !== 'reschedule') continue;
    const fields = ['startDate', 'startTime', 'endDate', 'endTime'].map(field => optionalString(change, field));
    const [startDate, startTime, endDate, endTime] = fields;
    if (fields.every(value => value === undefined)) fail(`「${title}」没有写改到什么时候`);
    for (const day of [startDate, endDate]) if (day !== undefined && !isLedgerDay(day)) fail(`日期无效：${day}`);
    for (const time of [startTime, endTime]) if (time !== undefined && !TIME.test(time)) fail(`时刻无效：${time}`);
    const newStart = startDate ?? (plan.startDate as string | null);
    if (newStart == null && (startTime !== undefined || endTime !== undefined || endDate !== undefined)) fail(`「${title}」还没有日期，请写 startDate`);
    if (newStart != null && start != null && end != null && (newStart < start || (endDate ?? newStart) > end)) {
      fail(`「${title}」不在行程日期 ${start} 至 ${end} 之内`);
    }
    if (endDate !== undefined && newStart != null && endDate < newStart) fail(`「${title}」结束早于开始`);
  }
}

export const proposePlanChangesTool: SceneTool = {
  definition: proposePlanChangesDefinition,
  readOnly: false,
  drafts: true,
  async card(args, { reader, scope, ledgerId }) {
    if (scope !== 'ledger') return malformed();
    if (!ledgerId) malformed();
    validatePlanChanges(object(args), await reader.ledgerFacts(ledgerId!));
    return { kind: 'planChanges', targetLedgerId: null };
  },
};
