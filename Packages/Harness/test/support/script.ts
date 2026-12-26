/** A call to a chat function the way the model now makes it in home, ledger and trip chats: one repl script. */
export const scriptCall = (name: string, args: unknown = {}) =>
  ({ name: 'repl', arguments: JSON.stringify({ code: `return tools.${name}(${JSON.stringify(args)});` }) });

/** The value after "Result: " in a repl or poll answer, or undefined. */
export function resultValue(text: string): any {
  try { return JSON.parse(/^Result: (.*)$/m.exec(text)![1]); } catch { return undefined; }
}