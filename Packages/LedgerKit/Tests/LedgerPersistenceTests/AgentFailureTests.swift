import LedgerPersistence
import Testing

@Test func failedRepliesShowLocalizedTextForCodesAndNeverRawErrors() {
    #expect(AgentFailure.text("Aborted") == "Stopped")
    #expect(AgentFailure.text("aborted") == "Stopped")
    #expect(AgentFailure.text("interrupted") == "The reply was interrupted")
    #expect(AgentFailure.text("The request timed out.") == "The connection timed out. Please try again.")
    #expect(AgentFailure.text("lobehubAuth") == "Your LobeHub sign-in expired. Please sign in again.")
    #expect(AgentFailure.text("lobehubQuota") == "Your LobeHub quota is used up")
    #expect(AgentFailure.text("quotaExceeded") == "Not enough AI points")
    #expect(AgentFailure.text("quotaExceededPro") == "This month's AI points are used up")
    #expect(AgentFailure.text("storageQuotaExceeded") == "The temporary photo relay is full. Your photo is saved on this device. Please try again later.")
    #expect(AgentFailure.text("TypeError: undefined is not a function") == "Couldn't finish. Please try again.")
    #expect(AgentFailure.text("ledgerUnavailable") == "The target ledger was deleted or marked done")
    #expect(AgentFailure.text("failed") == "Couldn't finish. Please try again.")
    #expect(AgentFailure.text("chatBusy") == "This chat is replying on another device. Try again when it finishes.")
    #expect(AgentFailure.text("backgroundStopped") == "The reply stopped when Nyatabi went to the background. Keep the app open and tap Retry.")
    #expect(AgentFailure.text("backgroundStoppedLocal") == "The reply stopped when Nyatabi went to the background. Keep the app open and tap Retry, or turn on Cloud Sync in Settings → Privacy so replies can finish in the background.")
    #expect(AgentFailure.text(nil) == "Couldn't finish. Please try again.")
}
