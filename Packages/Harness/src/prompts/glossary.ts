import enLatn from './glossary/en-Latn.json' with { type: 'json' };
import jaJpan from './glossary/ja-Jpan.json' with { type: 'json' };
import zhHans from './glossary/zh-Hans.json' with { type: 'json' };

type Term = { concept: string; term: string; avoid?: string[] };

const glossaries: Record<string, Term[]> = {
  'en-Latn': enLatn,
  'ja-Jpan': jaJpan,
  'zh-Hans': zhHans,
};

function glossaryKey(locale: string): string | null {
  try {
    const { language, script } = new Intl.Locale(locale).maximize();
    return script ? `${language}-${script}` : language;
  } catch {
    return null;
  }
}

export function glossary(locale: string): string | null {
  const key = glossaryKey(locale);
  const terms = key ? glossaries[key] : undefined;
  if (!terms) return null;
  return terms.map(({ concept, term, avoid }) => `${concept}: ${term}${avoid ? ` (never ${avoid.join(', ')})` : ''}`).join('\n');
}
