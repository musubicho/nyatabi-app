import type { SceneTool } from '../tools/support/sceneTool.ts';

/** What a chat reads besides its scene's tools: a ledger and its expenses, or the home screen. */
export type Reads = 'ledger' | 'home';

/** How the model reaches a chat's tools. */
export interface ChatMode {
  /** The tools the model calls, built from the tools the scene offers. */
  tools(scene: readonly SceneTool[], reads: Reads): SceneTool[];
}
