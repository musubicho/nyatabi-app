import type { ChatOptions, ChatScene } from '../scenes/types.ts';
import { offeredTools, type SceneTool } from '../tools/support/sceneTool.ts';
import { classicMode } from './classic/index.ts';
import { codeMode } from './code/index.ts';
import type { ChatMode, ModeName } from './types.ts';

export type { ModeName, Reads } from './types.ts';

const modes: Record<ModeName, ChatMode> = { classic: classicMode, code: codeMode };

/** The one place that picks a mode: a host that can run code gets code mode. */
export const modeOf = (host: { code?: unknown }): ModeName => (host.code ? 'code' : 'classic');

/** The tools the model calls in this chat. A scene that does not read through a mode (the group chat) keeps its own tools. */
export function modeTools(scene: ChatScene, options: ChatOptions, mode: ModeName): SceneTool[] {
  const tools = scene.tools(options);
  // The mode's own tools follow the same read-only and cloud rules as the scene's.
  return scene.reads ? offeredTools(modes[mode].tools(tools, scene.reads), options) : tools;
}
