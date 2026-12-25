import { locationText, parseUserLocation, shownNearby } from '../context/location.ts';
import { addTurnPlaces } from './support/turnPlaces.ts';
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
    const location = parseUserLocation(await context.turn.locationRequest);
    const now = Date.now();
    // The places it shows join this message's list once, so a proposal can attach them by the refs shown here.
    context.turn.sharedRefs ??= addTurnPlaces(context.turn, shownNearby(location, now).map(place => ({ provider: 'apple' as const, name: place.name,
      address: place.address, latitude: place.latitude, longitude: place.longitude })));
    return { text: locationText(location, now, true, context.turn.sharedRefs) };
  },
};
