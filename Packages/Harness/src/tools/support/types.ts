export interface ToolDefinition {
  execution: 'either' | 'client' | 'server';
  name: string;
  label: string;
  description: string;
  parameters: Record<string, unknown>;
  instructions?: string;
}
