const EPOCH_MS = 1_790_553_600_000n;
const RANDOM_BITS = 22n;
let last = 0n;

export function advanceIds(beyond: string): void {
  const value = BigInt(beyond);
  if (value > last) last = value;
}

export function newEntityId(nowMs = Date.now(), random = Math.floor(Math.random() * 2 ** 22)): string {
  const elapsed = BigInt(Math.floor(nowMs)) - EPOCH_MS;
  const candidate = ((elapsed > 0n ? elapsed : 0n) << RANDOM_BITS) | (BigInt(random) & ((1n << RANDOM_BITS) - 1n));
  last = candidate > last ? candidate : last + 1n;
  return last.toString();
}
