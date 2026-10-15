import { hasWebSearch } from '../../src/agent/modelsRuntime.ts';
import { configurationKey } from '../../src/configuration.ts';
import { compactionInstruction, compactionLimits } from '../../src/prompts/compaction.ts';
import { ledgerFormInput, ledgerFormPrompt, ledgerFormTool } from '../../src/scenes/form/ledger.ts';
import { chatSystemPrompt, toolDefinitions } from '../../src/scenes/index.ts';
import { ledgerSchema } from '../../src/tools/support/ledgerSchema.ts';
import { type Fixture, Mismatch } from './support.ts';

export function checkPrompts(fixture: Fixture): string[] {
  const m = new Mismatch();
  for (const scope of ['trip', 'ledger', 'home'] as const) {
    const recorded = fixture.scopes[scope];
    const prompt = chatSystemPrompt(scope);
    m.equal(`${scope} systemPrompt`, prompt, recorded.systemPrompt);
    const tools = toolDefinitions(scope);
    m.equal(`${scope} tools`, tools.map(t => [t.name, t.label, t.description]), recorded.tools.map((t: any) => [t.name, t.label, t.description]));
    tools.forEach((tool, index) => m.equal(`${scope} ${tool.name} parameters`, sortDeep(tool.parameters), sortDeep(recorded.tools[index].parameters)));
    for (const config of recorded.configurations) {
      const searchPrompt = chatSystemPrompt(scope, hasWebSearch(config.encodedModel));
      m.equal(`${scope} configurationKey ${config.provider}/${config.images}`, configurationKey(config.encodedModel, searchPrompt, tools), config.configurationKey);
    }
  }
  m.equal('compaction prompt', compactionInstruction('{keptFrom}'), fixture.compaction.prompt);
  m.equal('compaction limits', [compactionLimits.maxTokens, compactionLimits.timeoutMs], [fixture.compaction.maxTokens, fixture.compaction.timeoutMilliseconds]);
  const form = fixture.ledgerForm;
  m.equal('form tool', [ledgerFormTool.name, ledgerFormTool.label, ledgerFormTool.description, ledgerFormTool.resultText],
    [form.toolName, form.toolLabel, form.toolDescription, form.toolResultText]);
  m.equal('form schema', sortDeep(ledgerSchema), sortDeep(form.parameters));
  m.equal('form prompt knowsMe', ledgerFormPrompt(true), form.promptKnowsMe);
  m.equal('form prompt unknown', ledgerFormPrompt(false), form.promptUnknown);
  for (const sample of form.inputs) {
    const [head, json, tail] = splitForm(ledgerFormInput(sample.form, sample.text));
    const [eHead, eJson, eTail] = splitForm(sample.expected);
    m.equal('form input text', [head, tail], [eHead, eTail]);
    m.equal('form input json', sortDeep(JSON.parse(json)), sortDeep(JSON.parse(eJson)));
  }
  return m.failures;
}

function splitForm(text: string): [string, string, string] {
  const start = text.indexOf('\n') + 1;
  const end = text.indexOf('\n</form>');
  return [text.slice(0, start), text.slice(start, end), text.slice(end)];
}

export function sortDeep(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(sortDeep);
  if (value && typeof value === 'object') {
    return Object.fromEntries(Object.keys(value).sort().map(key => [key, sortDeep((value as Record<string, unknown>)[key])]));
  }
  return value;
}
