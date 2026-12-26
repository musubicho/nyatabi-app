import { findScreen, findSetting } from '../app/catalog.ts';
import { fail, object, optionalString, string } from './support/parse.ts';
import type { SceneTool } from './support/sceneTool.ts';

export const openScreenTool: SceneTool = {
  readOnly: false,
  definition: {
    name: 'open_screen',
    execution: 'either',
    label: 'Open in app',
    description: 'Show a card with a button that opens a Nyatabi screen from <app_catalog>, scrolled to one of its settings when given.',
    parameters: {
      type: 'object', additionalProperties: false, required: ['screen'],
      properties: {
        screen: { type: 'string', description: 'A screen id from <app_catalog>.' },
        setting: { type: 'string', description: 'A setting id on that screen to highlight.' },
      },
    },
    instructions: 'When the user asks where something is, wants to do something only a screen can do, or asks to change a setting marked [N]. ledger.* screens open the current ledger, so only in a ledger chat. The user still has to tap Open on the card: say what to do there in one message; never say you opened, located or changed anything.',
  },
  async card(args, { scope }) {
    const input = object(args);
    const screenId = string(input, 'screen');
    const settingId = optionalString(input, 'setting');
    if (!findScreen(screenId)) fail(`Unknown screen "${screenId}". Use a screen id from <app_catalog>.`);
    if (screenId.startsWith('ledger.') && scope !== 'ledger') fail('Ledger screens open from a ledger chat; ask the user to open that ledger first.');
    if (settingId !== undefined) {
      const setting = findSetting(settingId);
      if (!setting) fail(`Unknown setting "${settingId}".`);
      if (setting!.screen !== screenId) fail(`${settingId} is on ${setting!.screen}, not ${screenId}.`);
    }
    return { kind: 'openScreen', targetLedgerId: null };
  },
};
