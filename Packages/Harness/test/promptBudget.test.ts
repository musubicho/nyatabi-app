import assert from 'node:assert/strict';
import { test } from 'node:test';

import { chatSystemPrompt, toolDefinitions } from '../src/scenes/index.ts';

// The fixed text a trip chat sends before any context: its system prompt and tool definitions, with every tool it can have
// (a reference chat with Cloud on and web search off, the largest set).
function fixedChars(): number {
  const prompt = chatSystemPrompt('trip', false, true, false, true);
  const tools = toolDefinitions('trip', true, false, true).map(({ name, description, parameters }) => ({ name, description, parameters }));
  return prompt.length + JSON.stringify(tools).length;
}

// The app catalog index, app_guide and open_screen (now show_card's <OpenScreen>) added about 2.8k characters, propose_settings_change about 0.6k (2026-12-26, a choice: the assistant has to know and set up the app).
// feedback adds a lazy line, about 0.3k (2026-12-27, a choice: users report app bugs through the assistant).
// Code mode declares the common functions whole and the rare ones in a line (tools.describe gives the rest); it was 34,009
// characters before declarations were shared and made lazy (2026-12-26). Expense changes and recall stay whole (see LAZY).
test('the trip chat stays within its fixed-text budget', () => {
  const chars = fixedChars();
  // propose_action's line adds 0.2k on top of feedback's. show_card declared whole (its components behind describe) adds about 1.3k
  // (2026-12-29, a choice: in a line the model never composed a card and answered where-is questions in words; evals/results/2026-12-29-ui-cards*).
  // The operations line (tools.run, 2026-12-29 app-operations) replaces the actions line; it grows with each area of operations.
  // tools.run (2026-12-29 app-operations): its declaration about 0.7k and the operations line in the catalog index about 1k.
  assert.ok(chars <= 33_000, `trip chat sends ${chars} characters of prompt and tools`);
});
