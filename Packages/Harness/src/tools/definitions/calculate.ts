import type { ToolDefinition } from './types.ts';

export const calculateDefinition: ToolDefinition = {
  name: 'calculate',
  execution: 'either',
  label: 'Calculate',
  description: 'Evaluate a decimal arithmetic expression with exact final rounding.',
  parameters: {
    type: 'object', additionalProperties: false, required: ['expression'],
    properties: {
      expression: { type: 'string', minLength: 1, maxLength: 2048, description: 'Arithmetic using decimal numbers, + - * / and parentheses, e.g. (10000 - 6328.50) / 3.' },
      decimal_places: { type: 'integer', minimum: 0, maximum: 12, description: 'Final decimal places; default 6. Use currency precision for money.' },
    },
  },
  instructions: 'For calculations supporting a trip or shared-expense task, answer simple arithmetic directly. Use calculate for complex decimal calculations, precise rounding or explicit tool verification within that scope. Combine the calculation into one expression. Use recorded totals and shares as given. Rounding is half away from zero.',
};
