import { foundationJSON } from './foundation.ts';
import type { ToolDefinition } from './tools/definitions.ts';

export interface ModelConfig {
  id: string;
  name: string;
  provider: string;
  api: 'anthropic-messages' | 'openai-completions';
  baseUrl: string;
  reasoning: boolean;
  input: ('text' | 'image')[];
  contextWindow: number;
  maxTokens: number;
  thinkingLevel?: string;
  cost: Record<string, number>;
}

export function configurationKey(model: ModelConfig, systemPrompt: string, tools: ToolDefinition[]): string {
  const toolKey = tools.map(tool => `${tool.name}\n${tool.description}\n${foundationJSON(tool.parameters)}`).join('\n');
  return `${foundationJSON(model)}\n${systemPrompt}\n${toolKey}`;
}
