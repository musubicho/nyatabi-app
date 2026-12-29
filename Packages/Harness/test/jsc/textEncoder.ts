// Bare jsc has no TextEncoder, which a dependency creates at load time; the app's runtime installs its own (AgentSDK Runtime globals.ts).
if (typeof (globalThis as { TextEncoder?: unknown }).TextEncoder === 'undefined') {
  (globalThis as { TextEncoder?: unknown }).TextEncoder = class {
    encode(text = ''): Uint8Array {
      const bytes: number[] = [];
      for (const char of text) {
        const point = char.codePointAt(0)!;
        if (point < 0x80) bytes.push(point);
        else if (point < 0x800) bytes.push(0xc0 | point >> 6, 0x80 | point & 63);
        else if (point < 0x10000) bytes.push(0xe0 | point >> 12, 0x80 | point >> 6 & 63, 0x80 | point & 63);
        else bytes.push(0xf0 | point >> 18, 0x80 | point >> 12 & 63, 0x80 | point >> 6 & 63, 0x80 | point & 63);
      }
      return new Uint8Array(bytes);
    }
  };
}
