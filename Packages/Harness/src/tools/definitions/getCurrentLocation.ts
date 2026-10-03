import type { ToolDefinition } from './types.ts';

export const getCurrentLocationDefinition: ToolDefinition = {
  name: 'get_current_location',
  label: '请求一次定位',
  description: 'Ask the phone to share its current location and nearby food places once, for this turn only.',
  parameters: { type: 'object', properties: {}, additionalProperties: false },
  instructions: 'Use when the user asks about places near them and no fresh location is available, or asks to refresh their location. The phone asks for one-time sharing when automatic sharing is off. Respect denied or unavailable results: do not ask again in this turn; ask for an area if needed. This does not turn on automatic sharing. Never request location for an unrelated task or when the user specified another search area.',
};
