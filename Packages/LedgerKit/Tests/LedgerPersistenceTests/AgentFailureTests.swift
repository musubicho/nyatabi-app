import LedgerPersistence
import Testing

@Test func failedRepliesShowLocalizedTextForCodesAndNeverRawErrors() {
    #expect(AgentFailure.text("Aborted") == "Stopped")
    #expect(AgentFailure.text("aborted") == "Stopped")
    #expect(AgentFailure.text("interrupted") == "The reply was interrupted")
    #expect(AgentFailure.text("The request timed out.") == "No network connection. Connect and try again.")
    #expect(AgentFailure.text("lobehubAuth") == "Your LobeHub sign-in expired. Please sign in again.")
    #expect(AgentFailure.text("lobehubQuota") == "Your LobeHub quota is used up")
    #expect(AgentFailure.text("quotaExceeded") == "This month's free AI quota is used up")
    #expect(AgentFailure.text("quotaExceededPro") == "AI quota for this period is used up")
    #expect(AgentFailure.text("imageQuotaExceeded") == "The photo recognition quota is used up")
    #expect(AgentFailure.text("storageQuotaExceeded") == "Cloud photo storage is full. Free up space in Settings › Storage.")
    #expect(AgentFailure.text("TypeError: undefined is not a function") == "Couldn't finish. Please try again.")
    #expect(AgentFailure.text("ledgerUnavailable") == "The target ledger was deleted or marked done")
    #expect(AgentFailure.text("failed") == "Couldn't finish. Please try again.")
    #expect(AgentFailure.text("chatBusy") == "This chat is replying on another device. Try again when it finishes.")
    #expect(AgentFailure.text("backgroundStopped") == "The reply stopped when Nyatabi went to the background. Keep the app open and tap Retry.")
    #expect(AgentFailure.text("backgroundStoppedLocal") == "The reply stopped when Nyatabi went to the background. Keep the app open and tap Retry, or turn on Cloud Sync in Settings → Privacy so replies can finish in the background.")
    #expect(AgentFailure.text(nil) == "Couldn't finish. Please try again.")
}
