import type { ToolOutcome } from '../../ports.ts';
import { ProposalFailure, fail, malformed } from './parse.ts';
import type { SceneTool, ValidationContext } from './sceneTool.ts';

export async function validateCard(tool: SceneTool | undefined, args: unknown, context: ValidationContext): Promise<ToolOutcome> {
  const conversation = await context.reader.conversation(context.conversationId);
  if (!conversation) throw new Error('Agent message has an invalid format or order');
  const scope = conversation.scope as 'home' | 'ledger';
  const ledgerId = (conversation.ledgerId as string | null) ?? null;
  try {
    if (!tool?.card) malformed();
    if (ledgerId && (await context.reader.ledger(ledgerId))?.archivedAt != null) {
      fail('This ledger is completed and read-only. Reopen it in the app before making changes.');
    }
    return await tool!.card!(args, { ...context, scope, ledgerId });
  } catch (error) {
    if (error instanceof ProposalFailure) return { error: error.message };
    throw error;
  }
}
