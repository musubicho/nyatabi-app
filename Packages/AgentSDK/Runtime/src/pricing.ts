import { ANTHROPIC_MODELS } from '@earendil-works/pi-ai/providers/anthropic.models';
import { OPENAI_MODELS } from '@earendil-works/pi-ai/providers/openai.models';

type Cost = { input: number; output: number; cacheRead: number; cacheWrite: number };
type Priced = { provider: string; id: string; api: string; cost: Cost };

const catalogs: Record<string, Record<string, { cost: Cost }> | undefined> = {
  anthropic: ANTHROPIC_MODELS as never,
  openai: OPENAI_MODELS as never,
};

export function withCatalogPrice<T extends Priced>(model: T): T {
  if (model.api === 'lobehub-webapi' || Object.values(model.cost).some(price => price > 0)) return model;
  const entry = catalogs[model.provider]?.[model.id];
  return entry ? { ...model, cost: entry.cost } : model;
}
