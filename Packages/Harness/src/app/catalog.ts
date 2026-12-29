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

export interface CatalogAction {
  id: string;
  summary: string;
  via: string;
}

export const catalog = data as { screens: CatalogScreen[]; settings: CatalogSetting[]; actions: CatalogAction[] };

const screens = new Map(catalog.screens.map(screen => [screen.id, screen]));
const settings = new Map(catalog.settings.map(setting => [setting.id, setting]));

export const findScreen = (id: string) => screens.get(id);
export const findSetting = (id: string) => settings.get(id);

const groups = [...new Set([...catalog.settings, ...catalog.actions].map(entry => entry.id.split('.')[0]))];

let index: string | undefined;

// Ids only, grouped, so the whole app costs about 1.5k characters of prompt; app_guide gives summaries, values, defaults and paths.
// Marks: L a ledger setting (current ledger only), P needs Pro, N the assistant may only open its screen.
/** Every screen, setting and action id, grouped. */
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
    `actions: ${catalog.actions.map(action => action.id).join(', ')}`,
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

export type Guide = { screens: CatalogScreen[]; settings: GuideSetting[]; actions: CatalogAction[] } | { error: string };

const withPath = (setting: CatalogSetting): GuideSetting => ({ ...setting, path: screens.get(setting.screen)!.path });

/** A screen, setting or action by id, or every entry of a group such as "footprint". */
export function appGuide(topic: string): Guide {
  const screen = screens.get(topic);
  if (screen) return { screens: [screen], settings: catalog.settings.filter(setting => setting.screen === topic).map(withPath), actions: [] };
  const exact = (entry: { id: string }) => entry.id === topic;
  const inGroup = (entry: { id: string }) => entry.id.startsWith(`${topic}.`) || entry.id === topic;
  const match = settings.has(topic) || catalog.actions.some(exact) ? exact : inGroup;
  const found = { screens: [], settings: catalog.settings.filter(match).map(withPath), actions: catalog.actions.filter(match) };
  if (found.settings.length || found.actions.length) return found;
  return { error: `Unknown topic "${topic}". Use a screen, setting or action id from <app_catalog>, or a group: ${groups.join(', ')}.` };
}
