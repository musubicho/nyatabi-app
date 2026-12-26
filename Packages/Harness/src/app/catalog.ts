import data from './catalog.json' with { type: 'json' };

// What the app can do and where: the one list the prompt index, app_guide, open_screen and the app's SettingsRegistry all follow.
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

function settingLine(setting: CatalogSetting): string {
  const marks = [setting.scope === 'ledger' ? 'ledger' : '', setting.pro ? 'Pro' : '', setting.risk === 'navigate' ? 'open only' : ''].filter(Boolean);
  return `${setting.id}${marks.length ? ` [${marks.join(', ')}]` : ''}: ${setting.summary}`;
}

let index: string | undefined;

/** One line per screen, setting and action; app_guide gives values, defaults and paths. */
export function catalogIndex(): string {
  index ??= [
    '<app_catalog>',
    'Screens:',
    ...catalog.screens.map(screen => `${screen.id}: ${screen.summary}`),
    'Settings:',
    ...catalog.settings.map(settingLine),
    'Actions:',
    ...catalog.actions.map(action => `${action.id}: ${action.summary}`),
    '</app_catalog>',
  ].join('\n');
  return index;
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
