import type { ChatOptions, ChatScene } from '../scenes/types.ts';
import { offeredTools, type SceneTool } from '../tools/support/sceneTool.ts';
import { codeMode } from './code/index.ts';

export type { Reads } from './types.ts';

/** The tools the model calls in this chat. A scene that does not read through code mode (the group chat) keeps its own tools. */
export function modeTools(scene: ChatScene, options: ChatOptions): SceneTool[] {
  const tools = scene.tools(options);
  // Code mode's own tools follow the same read-only and cloud rules as the scene's.
  return scene.reads ? offeredTools(codeMode.tools(tools, scene.reads), options) : tools;
}
