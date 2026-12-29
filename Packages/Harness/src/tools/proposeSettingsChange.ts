import { type CatalogSetting, findSetting } from '../app/catalog.ts';
import { graphemeCount, trimSwift } from '../foundation.ts';
import { code, fail, object, string } from './support/parse.ts';
import type { CardContext, SceneTool } from './support/sceneTool.ts';

const MAX_CHANGES = 10;
const MAX_TEXT = 60;

// The value as the app stores it, written as text ("false", "30", "JPY"), or a failure saying what the setting takes.
function normalized(setting: CatalogSetting, raw: string): string {
  const value = trimSwift(raw, 'whitespaces');
  const list = Array.isArray(setting.values) ? setting.values.map(String) : null;
  switch (setting.type) {
    case 'bool':
      if (value !== 'true' && value !== 'false') fail(`${setting.id} takes true or false.`);
      return value;
    case 'enum':
      if (!list?.includes(value)) fail(`${setting.id} takes one of: ${list?.join(', ')}.`);
      return value;
    case 'text':
      if (!value || graphemeCount(value) > MAX_TEXT) fail(`${setting.id} takes a name of 1 to ${MAX_TEXT} characters.`);
      return value;
    case 'currency': {
      const currency = code(value);
      if (!/^[A-Z]{3}$/.test(currency)) fail(`${setting.id} takes an ISO 4217 currency code such as JPY.`);
      return currency;
    }
    case 'dateRange': {
      const match = /^(\d{4}-\d{2}-\d{2})\.\.(\d{4}-\d{2}-\d{2})$/.exec(value);
      const valid = (day: string) => !Number.isNaN(Date.parse(`${day}T00:00:00Z`)) && new Date(`${day}T00:00:00Z`).toISOString().startsWith(day);
      if (!match || !valid(match[1]) || !valid(match[2]) || match[2] < match[1]) fail(`${setting.id} takes trip dates as YYYY-MM-DD..YYYY-MM-DD, the end not before the start.`);
      return value;
    }
    case 'timeZone':
      if (!/^[A-Za-z_]+(\/[A-Za-z0-9_+-]+)+$|^UTC$/.test(value)) fail(`${setting.id} takes an IANA time zone such as Asia/Tokyo.`);
      return value;
    default:
      return fail(`${setting.id} cannot be changed from chat; show_card with <OpenScreen screen="${setting.screen}" /> sends the user there.`);
  }
}

/** Checks a list of setting changes one by one (the settings card and tools.run's settings.change) and returns them normalized. */
export async function checkSettingChanges(raw: unknown, { reader, scope, ledgerId }: Pick<CardContext, 'reader' | 'scope' | 'ledgerId'>) {
  if (!Array.isArray(raw) || !raw.length) fail('Give at least one change.');
  if ((raw as unknown[]).length > MAX_CHANGES) fail(`Give at most ${MAX_CHANGES} changes.`);
  const current = await reader.appSettings?.(ledgerId) ?? {};
  const seen = new Set<string>();
  const changes: { id: string; value: string }[] = [];
  for (const item of raw as unknown[]) {
    const change = object(item);
    const id = string(change, 'id');
    const setting = findSetting(id) ?? fail(`Unknown setting "${id}". Use a setting id from <app_catalog>.`);
    if (setting.risk === 'navigate') fail(`${id} is changed by the user on its screen; show_card with <OpenScreen screen="${setting.screen}" /> instead.`);
    if (setting.scope === 'ledger' && scope !== 'ledger') fail(`${id} belongs to a ledger; change it from that ledger chat.`);
    if (seen.has(id)) fail(`Name each setting once; ${id} is repeated.`);
    seen.add(id);
    const value = normalized(setting, String(change.value ?? ''));
    const now = current[id];
    if (now !== null && now !== undefined && String(now) === value) fail(`${id} is already ${value}; nothing to change.`);
    changes.push({ id, value });
  }
  return changes;
}

export const proposeSettingsChangeTool: SceneTool = {
  readOnly: false,
  definition: {
    name: 'propose_settings_change',
    execution: 'either',
    label: 'Settings card',
    description: 'Card that changes <app_catalog> settings when the user taps Apply.',
    parameters: {
      type: 'object', additionalProperties: false, required: ['changes'],
      properties: {
        changes: {
          type: 'array', minItems: 1, maxItems: MAX_CHANGES,
          items: {
            type: 'object', additionalProperties: false, required: ['id', 'value'],
            properties: { id: { type: 'string' }, value: { type: 'string', description: 'As text; dates YYYY-MM-DD..YYYY-MM-DD' } },
          },
        },
      },
    },
    instructions: 'To change settings; check app_guide for values. Not [N]: a show_card with only <OpenScreen> to its screen. Several related or dependent settings the user may want to adjust: show_card. Say what Apply will change: until the user taps it nothing has changed, so never say it did.',
  },
  async card(args, context) {
    await checkSettingChanges(object(args).changes, context);
    return { kind: 'settingsChange', targetLedgerId: null };
  },
};
