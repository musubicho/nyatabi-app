import { configurationKey } from '../src/configuration.ts';
import { chatMiddleware, memoryMiddleware } from '../src/context/middlewares.ts';
import { prepareContext } from '../src/context/pipeline.ts';
import { userContext } from '../src/context/tags.ts';
import type { SealRequest } from '../src/ports.ts';
import { hasWebSearch } from '../src/agent/modelsRuntime.ts';
import { chatSystemPrompt } from '../src/prompts/chat.ts';
import { compactionInstruction, compactionLimits } from '../src/prompts/compaction.ts';
import { ledgerFormInput, ledgerFormPrompt, ledgerFormTool } from '../src/prompts/ledgerForm.ts';
import { memoryPrompt } from '../src/prompts/memory.ts';
import { ledgerSchema, toolDefinitions } from '../src/tools/definitions.ts';
import { replayReader, replayStore } from '../test/parity/replay.ts';
import { parseKeepingNumbers, swiftJSON } from './swift-json.ts';

function round(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(round);
  if (value && typeof value === 'object') {
    return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, key === 'timestamp' && typeof item === 'number' ? Math.round(item) : round(item)]));
  }
  return value;
}

export async function recordContext(text: string): Promise<string> {
  const fixture = JSON.parse(text);
  const raw = parseKeepingNumbers(text) as { calls: { expected: Record<string, unknown> }[] };
  for (const [index, call] of fixture.calls.entries()) {
    if (call.kind !== 'prepare') continue;
    const { input, env, expected } = call;
    const sealed: SealRequest[] = [];
    const store = replayStore(call, sealed);
    const reader = replayReader(call.ports);
    const plan = call.compaction?.plan;
    const result = await prepareContext(store, {
      runId: input.runId, afterTools: input.afterTools, configurationKey: input.configurationKey, systemPrompt: input.systemPrompt,
      userContext: userContext(env), timeZone: env.timeZone, compaction: plan && call.compaction.summary ? { plan: { runId: input.runId, ...plan }, summary: call.compaction.summary, evaluatedAt: env.now } : undefined,
      middleware: input.afterTools ? [memoryMiddleware(store, reader)]
        : chatMiddleware(store, reader, env, { kind: input.scope, ledgerId: input.ledgerId, defaultTargetId: input.defaultTargetId }, input.runId),
      newId: () => expected.sessionId,
    });
    const target = raw.calls[index].expected;
    if (JSON.stringify(round(result.entries)) !== JSON.stringify(round(expected.entries))) target.entries = result.entries;
    const seal = sealed[0];
    if (seal) {
      target.boundary = seal.boundary;
      target.contributions = seal.contributions;
      if (seal.newSession) target.session = seal.newSession;
    }
  }
  return swiftJSON(raw) + (text.endsWith('\n') ? '\n' : '');
}

export function recordPrompts(text: string): string {
  const raw = parseKeepingNumbers(text) as { scopes: Record<string, Record<string, unknown>> };
  const ledger = raw.scopes.ledger as { configurations: Record<string, unknown>[] };
  raw.scopes.trip ??= { ...ledger, configurations: ledger.configurations.map(config => ({ ...config })) };
  for (const scope of ['trip', 'ledger', 'home'] as const) {
    const recorded = raw.scopes[scope];
    const tools = toolDefinitions(scope);
    recorded.systemPrompt = chatSystemPrompt(scope);
    recorded.tools = tools.map(tool => ({ name: tool.name, label: tool.label, description: tool.description, parameters: tool.parameters }));
    const parsed = (JSON.parse(text) as { scopes: Record<string, { configurations: { encodedModel: never }[] }> }).scopes;
    const plain = (parsed[scope] ?? parsed.ledger).configurations;
    (recorded.configurations as Record<string, unknown>[]).forEach((config, index) => {
      const model = plain[index].encodedModel as { api: string; baseUrl: string };
      config.configurationKey = configurationKey(model as never, chatSystemPrompt(scope, hasWebSearch(model)), tools);
    });
  }
  const form = (raw as unknown as { ledgerForm: Record<string, unknown> & { inputs: { form: never; text: string; expected: string }[] } }).ledgerForm;
  Object.assign(form, {
    toolName: ledgerFormTool.name, toolLabel: ledgerFormTool.label, toolDescription: ledgerFormTool.description, toolResultText: ledgerFormTool.resultText,
    parameters: ledgerSchema, promptKnowsMe: ledgerFormPrompt(true), promptUnknown: ledgerFormPrompt(false),
  });
  for (const sample of form.inputs) sample.expected = ledgerFormInput(sample.form, sample.text);
  const prompts = raw as unknown as Record<'compaction' | 'memory', { prompt: string; maxTokens?: number; timeoutMilliseconds?: number }>;
  Object.assign(prompts.compaction, { prompt: compactionInstruction('{keptFrom}'), maxTokens: compactionLimits.maxTokens, timeoutMilliseconds: compactionLimits.timeoutMs });
  prompts.memory.prompt = memoryPrompt;
  return swiftJSON(raw) + (text.endsWith('\n') ? '\n' : '');
}
