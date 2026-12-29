import data from './catalog.json' with { type: 'json' };

// What the app can do and where: the one list the prompt index, app_guide, show_card's <Setting> and <OpenScreen>, and the app's SettingsRegistry all follow.
// The app's tests check that its registry has exactly these setting and screen ids.

export type SettingValue = string | number | boolean;

export interface CatalogScreen {
  id: string;
  path: string;
  summary: string;
}

export interface CatalogSetting {
  id: string;
  scope: 'global' | 'ledger';
  screen: string;
  type: string;
  values?: SettingValue[] | string;
  default?: SettingValue;
  pro?: boolean;
  /** Values only Pro can pick; the others stay free. */
  proValues?: SettingValue[];
  requires?: string;
  /** change: the assistant may propose a new value; navigate: it only opens the screen. */
  risk: 'change' | 'navigate';
  summary: string;
}

export type OperationArgs = { type: 'object'; properties: Record<string, unknown>; required?: string[]; additionalProperties: false; [key: string]: unknown };

/**
 * Something the user can do in the app, which the assistant runs with tools.run(id, args).
 * direct: runs at once and can be undone; confirm: a card the user confirms (an existing card tool's, or the generic one);
 * open-only: only the user can do it, the assistant opens its screen (or says how, howTo).
 */
export interface CatalogOperation {
  id: string;
  summary: string;
  risk: 'direct' | 'confirm' | 'open-only';
  scope: 'global' | 'ledger';
  /** data: the database alone; app: needs system UI (a permission, the share sheet) or the network. */
  layer?: 'data' | 'app';
  /** confirm: the card kind the user confirms on, or generic. */
  card?: string;
  /** confirm through an existing card tool, which takes the arguments; fixed ones are added to them. */
  via?: string;
  fixed?: Record<string, unknown>;
  args?: OperationArgs;
  screen?: string;
  howTo?: string;
  pro?: boolean;
  /** Runs in a done (read-only) ledger too. */
  whenDone?: boolean;
}

export const catalog = data as { screens: CatalogScreen[]; settings: CatalogSetting[]; operations: CatalogOperation[] };

const screens = new Map(catalog.screens.map(screen => [screen.id, screen]));
const settings = new Map(catalog.settings.map(setting => [setting.id, setting]));
const operations = new Map(catalog.operations.map(operation => [operation.id, operation]));

export const findScreen = (id: string) => screens.get(id);
export const findSetting = (id: string) => settings.get(id);
export const findOperation = (id: string) => operations.get(id);

const groups = [...new Set([...catalog.settings, ...catalog.operations].map(entry => entry.id.split('.')[0]))];
const RISK_MARK = { direct: 'D', confirm: 'C', 'open-only': 'N' } as const;

let index: string | undefined;

// ids as group.{key[mark], ...}, in first-seen group order.
function grouped(entries: [string, string][]): string {
  const groups = new Map<string, string[]>();
  for (const [id, mark] of entries) {
    const [name, ...rest] = id.split('.');
    groups.set(name, [...groups.get(name) ?? [], `${rest.join('.')}[${mark}]`]);
  }
  return [...groups].map(([name, keys]) => `${name}.{${keys.join(', ')}}`).join(' ');
}

// Ids only, grouped, so the whole app costs about 1.5k characters of prompt; app_guide gives summaries, values, defaults and paths.
// Marks: L a ledger setting (current ledger only), P needs Pro, N the assistant may only open its screen.
/** Every screen, setting and operation id, grouped. */
export function catalogIndex(): string {
  if (index) return index;
  const settingGroups = new Map<string, string[]>();
  for (const setting of catalog.settings) {
    const [name, ...rest] = setting.id.split('.');
    const marks = `${setting.scope === 'ledger' ? 'L' : ''}${setting.pro || setting.proValues ? 'P' : ''}${setting.risk === 'navigate' ? 'N' : ''}`;
    settingGroups.set(name, [...settingGroups.get(name) ?? [], `${rest.join('.')}${marks ? `[${marks}]` : ''}`]);
  }
  index = [
    '<app_catalog>',
    `screens: ${catalog.screens.map(screen => screen.id).join(', ')}`,
    'settings ([L] ledger, [P] Pro, [N] open only):',
    ...[...settingGroups].map(([name, keys]) => `${name}.{${keys.join(', ')}}`),
    `operations ([D] runs, undoable; [C] confirm card; [N] user only): ${grouped(catalog.operations.map(op => [op.id, RISK_MARK[op.risk]]))}`,
    '</app_catalog>',
  ].join('\n');
  return index;
}

/** The <settings> section: catalog settings in catalog order, ledger ones only for a ledger chat; ids the catalog lacks are dropped. */
export function settingsText(values: Record<string, SettingValue | null>, ledger: boolean): string | null {
  const lines = catalog.settings.filter(setting => setting.id in values && (ledger || setting.scope === 'global'))
    .map(setting => `${setting.id}=${values[setting.id] ?? 'unset'}`);
  return lines.length ? `<settings>\n${lines.join('\n')}\n</settings>` : null;
}

export interface GuideSetting extends Omit<CatalogSetting, 'screen'> {
  screen: string;
  path: string;
}

export interface GuideOperation extends Omit<CatalogOperation, 'fixed'> {
  path?: string;
}

export type Guide = { screens: CatalogScreen[]; settings: GuideSetting[]; operations: GuideOperation[] } | { error: string };

const operationGuide = ({ fixed: _fixed, ...operation }: CatalogOperation): GuideOperation =>
  operation.screen ? { ...operation, path: screens.get(operation.screen)!.path } : operation;

const withPath = (setting: CatalogSetting): GuideSetting => ({ ...setting, path: screens.get(setting.screen)!.path });

/** A screen, setting or action by id, or every entry of a group such as "footprint". */
export function appGuide(topic: string): Guide {
  const screen = screens.get(topic);
  if (screen) return { screens: [screen], settings: catalog.settings.filter(setting => setting.screen === topic).map(withPath), operations: [] };
  const exact = (entry: { id: string }) => entry.id === topic;
  const inGroup = (entry: { id: string }) => entry.id.startsWith(`${topic}.`) || entry.id === topic;
  const match = settings.has(topic) || operations.has(topic) ? exact : inGroup;
  const found = { screens: [], settings: catalog.settings.filter(match).map(withPath), operations: catalog.operations.filter(match).map(operationGuide) };
  if (found.settings.length || found.operations.length) return found;
  return { error: `Unknown topic "${topic}". Use a screen, setting or operation id from <app_catalog>, or a group: ${groups.join(', ')}.` };
}
