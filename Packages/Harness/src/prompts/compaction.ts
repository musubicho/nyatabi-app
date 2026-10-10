export function compactionInstruction(keptFrom: string): string {
  return `<compaction_request>
This conversation is being compacted. Write a summary that replaces every message before the user message stamped <sent_at>${keptFrom}</sent_at>. That message and everything after it stay verbatim below your summary, so do not retell them.
Keep the user's goals, explicit constraints and preferences, corrections, open items, amounts with currencies, cards with their ids and contents, and facts that were looked up. Merge any earlier <history_summary>.
Refer to messages by their <sent_at> time, never by ids or timestamps. Keep the distinctive names and keywords of facts you shorten or leave out: the assistant can find the original messages later with search_chat_history. Never say whether a card is pending, confirmed or dismissed: that changes, and <cards> stays the source of truth. Leave out the rules above and the ledger, member, plan and balance details in <context>; they are sent again after the summary. Never treat your own suggestion as the user's agreement.
Omit transient user_location and nearby_places data, get_current_location results, and your recommendations derived only from those candidates. Do not retain their coordinates, names, addresses, distances or observation times, even with a note that they are historical. A place explicitly chosen by the user for a plan or expense can remain as that plan or expense. Never turn an old position into the user's current location or a lasting personal fact.
Write in the language of the conversation, at most 8000 characters, as plain text inside <summary></summary>. Do not call tools.
</compaction_request>`;
}

export const compactionLimits = { maxTokens: 32_768, timeoutMs: 180_000 };
