// Installed before the card runtime in the app (build.mjs prepends it to card-runtime.js): the runtime takes __checkTree at startup
// and runs it on every frame, so a branch a card's first frame did not show meets the same rules the harness checked at creation.
import { validateCardTree } from '../../../Harness/src/cards/validate.ts';

(globalThis as { __checkTree?: unknown }).__checkTree = (tree: Parameters<typeof validateCardTree>[0], scope: 'home' | 'ledger') =>
  validateCardTree(tree, { scope });
