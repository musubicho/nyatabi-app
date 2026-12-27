export interface ToolDefinition {
  execution: 'either' | 'client';
  name: string;
  label: string;
  description: string;
  parameters: Record<string, unknown>;
  instructions?: string;
}
