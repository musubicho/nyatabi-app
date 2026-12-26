import assert from 'node:assert/strict';
import { test } from 'node:test';

import type { ModeName } from '../src/modes/index.ts';
import { chatSystemPrompt, toolDefinitions } from '../src/scenes/index.ts';

// The fixed text a trip chat sends before any context: its system prompt and tool definitions, with every tool it can have
// (a reference chat with Cloud on and web search off, the largest set).
function fixedChars(mode: ModeName): number {
  const prompt = chatSystemPrompt('trip', false, true, false, true, mode);
  const tools = toolDefinitions('trip', true, false, true, mode).map(({ name, description, parameters }) => ({ name, description, parameters }));
  return prompt.length + JSON.stringify(tools).length;
}

// The app catalog index, app_guide and open_screen added about 2.8k characters to both, propose_settings_change about 0.6k (2026-12-26, a choice: the assistant has to know and set up the app).
// propose_action added 1.2k to classic and 0.2k to code mode, where it is declared in one line (2026-12-26, a choice: the assistant runs app actions);
// relocate's structured place had added 0.7k to classic just before.
// Shared tool text was 51,725 characters before it was slimmed (2026-12-26); a change that grows it past this must be a choice.
test('the classic trip chat stays within its fixed-text budget', () => {
  const chars = fixedChars('classic');
  assert.ok(chars <= 41_700, `classic trip chat sends ${chars} characters of prompt and tools`);
});

// feedback adds a lazy line, about 0.3k (2026-12-27, a choice: users report app bugs through the assistant).
// Code mode declares the common functions whole and the rare ones in a line (tools.describe gives the rest); it was 34,009
// characters before declarations were shared and made lazy (2026-12-26). Expense changes and recall stay whole (see LAZY).
test('the code-mode trip chat stays within its budget, well under the classic one', () => {
  const chars = fixedChars('code');
  // propose_action's line adds 0.2k on top of feedback's.
  assert.ok(chars <= 29_900, `code-mode trip chat sends ${chars} characters of prompt and tools`);
  // 0.74, not 0.7: classic lost its footprint tool when the footprint became code-mode-only (2026-12-26), so it shrank, and
  // the app catalog adds the same 2.8k to both.
  assert.ok(chars < fixedChars('classic') * 0.74);
});
