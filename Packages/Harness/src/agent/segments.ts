const BREAK = /<next\/>|\n[ \t]*\n/;
const LIST_ITEM = /^\s*([-*•]\s|\d+[.)]\s|\d+、)/;
const LIST_MARKER_PREFIX = /^([-*•]|\d+[.、)]?)$/;

const isList = (paragraph: string) => paragraph.split('\n').every(line => LIST_ITEM.test(line));

export function splitSegments(text: string): string[] {
  const segments: string[] = [];
  let previousIsList = false;
  for (const paragraph of text.split(BREAK).map(part => part.trim()).filter(Boolean)) {
    const list = isList(paragraph);
    if (list && previousIsList) segments[segments.length - 1] += `\n${paragraph}`;
    else segments.push(paragraph);
    previousIsList = list;
  }
  return segments;
}

export class SegmentBuffer {
  private text = '';
  private emitted = 0;

  push(delta: string): string[] {
    this.text += delta;
    return this.take(false);
  }

  breakBlock(): void {
    if (this.text) this.text += '\n\n';
  }

  flush(): string[] {
    return this.take(true);
  }

  private take(final: boolean): string[] {
    const segments = splitSegments(this.text);
    let ready = final ? segments.length : segments.length - 1;
    // A list may still absorb the paragraph being written, so it waits until that paragraph cannot start a list item.
    if (!final && ready > this.emitted && isList(segments[ready - 1])) {
      const next = segments[ready].split('\n')[0];
      if (LIST_ITEM.test(next) || LIST_MARKER_PREFIX.test(next)) ready--;
    }
    const out = segments.slice(this.emitted, ready);
    this.emitted = Math.max(this.emitted, ready);
    return out;
  }
}
