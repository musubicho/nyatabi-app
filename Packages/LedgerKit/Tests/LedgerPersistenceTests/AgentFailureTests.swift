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
    // Older builds stored this code when Cloud Sync was off; Cloud Sync no longer changes what happens in the background.
    #expect(AgentFailure.text("backgroundStoppedLocal") == AgentFailure.text("backgroundStopped"))
    #expect(AgentFailure.text(nil) == "Couldn't finish. Please try again.")
}

// The harness stores a relay refusal on the failed message as "<status> <body>"; the code inside still decides what the chat shows.
@Test func relayRefusalTextStoredOnAMessageReadsItsCode() {
    let consent = #"403 {"error":{"message":"Cloud AI consent is required","code":"AI_CONSENT_REQUIRED"}}"#
    #expect(AgentFailure.needsConsent(consent))
    #expect(AgentFailure.text(consent) == ServerErrorCode.aiConsentRequired.message + "\n" + ServerErrorCode.codeLine("AI_CONSENT_REQUIRED"))
    #expect(AgentFailure.text(#"409 {"error":{"message":"Too many","code":"AGENT_BUSY"}}"#).hasSuffix(ServerErrorCode.codeLine("AGENT_BUSY")))
    #expect(!AgentFailure.needsConsent("Model relay stream interrupted"))
}

@Test func serverCodesReadFromTheCatalogAndNameTheirCode() {
    #expect(AgentFailure.text("server:AGENT_BUSY") == ServerErrorCode.agentBusy.message + "\n" + ServerErrorCode.codeLine("AGENT_BUSY"))
    #expect(AgentFailure.text("server:A_CODE_THIS_BUILD_NEVER_SAW").hasSuffix(ServerErrorCode.codeLine("A_CODE_THIS_BUILD_NEVER_SAW")))
}
