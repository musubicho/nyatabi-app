import type { ToolDefinition } from './types.ts';

export const referenceSchema = {
  type: 'object',
  additionalProperties: false,
  properties: {
    before: { type: 'string', description: 'Message id; returns messages older than it. Omit to start from the newest.' },
    limit: { type: 'integer', minimum: 1, maximum: 20, description: 'How many messages, at most 20.' },
  },
};

export const referenceInstructions = `Reads the home-screen chat this ledger was created from (<reference_conversation> in <overview>), newest first in pages. Call it only when the excerpt lacks something the user refers to, such as plans or preferences discussed there. Page back with before = the oldest id you got. Read-only; it never shows messages from after the ledger was created.`;

export const readReferenceConversationDefinition: ToolDefinition = {
  name: 'read_reference_conversation',
  label: "回看新旅行对话",
  description: 'Read earlier messages of the home-screen chat this ledger was created from.',
  parameters: referenceSchema,
  instructions: referenceInstructions,
};
