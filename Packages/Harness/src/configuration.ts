import { foundationJSON } from './foundation.ts';
import type { ToolDefinition } from './tools/definitions/index.ts';

export interface ModelConfig {
  id: string;
  name: string;
  provider: string;
  api: 'anthropic-messages' | 'openai-completions' | 'lobehub-webapi';
  baseUrl: string;
  reasoning: boolean;
  input: ('text' | 'image')[];
  contextWindow: number;
  maxTokens: number;
  thinkingLevel?: string;
  cost: { input: number; output: number; cacheRead: number; cacheWrite: number };
}

export function configurationKey(model: ModelConfig, systemPrompt: string, tools: ToolDefinition[]): string {
  const toolKey = tools.map(tool => `${tool.name}\n${tool.description}\n${foundationJSON(tool.parameters)}`).join('\n');
  return `${foundationJSON(model)}\n${systemPrompt}\n${toolKey}`;
}
