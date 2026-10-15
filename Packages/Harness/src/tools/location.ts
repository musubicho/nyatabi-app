import { locationText, parseUserLocation } from '../context/location.ts';
import { type SceneTool, ToolRejection } from './support/sceneTool.ts';

export const getCurrentLocationTool: SceneTool = {
  readOnly: true,
  definition: {
    name: 'get_current_location',
    execution: 'client',
    label: '请求一次定位',
    description: 'Ask the phone to share its current location and nearby food places once, for this turn only.',
    parameters: { type: 'object', properties: {}, additionalProperties: false },
    instructions: 'Use for nearby requests without a fresh location, or an explicit refresh. If denied or unavailable, ask for an area instead of retrying. A specified search area needs no device location.',
  },
  validate: args => {
    if (!args || typeof args !== 'object' || Array.isArray(args) || Object.keys(args).length) throw new ToolRejection('This tool does not accept arguments.');
  },
  run: async (_args, context) => {
    context.turn.locationRequest ??= context.host.requestLocation?.(context.toolCallId, context.signal) ?? Promise.resolve({ status: 'unavailable' });
    return { text: locationText(parseUserLocation(await context.turn.locationRequest), Date.now(), true) };
  },
};
