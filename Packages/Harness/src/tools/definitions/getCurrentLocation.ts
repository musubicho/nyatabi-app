import type { ToolDefinition } from './types.ts';

export const getCurrentLocationDefinition: ToolDefinition = {
  name: 'get_current_location',
  execution: 'client',
  label: '请求一次定位',
  description: 'Ask the phone to share its current location and nearby food places once, for this turn only.',
  parameters: { type: 'object', properties: {}, additionalProperties: false },
  instructions: 'Use for nearby requests without a fresh location, or an explicit refresh. If denied or unavailable, ask for an area instead of retrying. A specified search area needs no device location.',
};
