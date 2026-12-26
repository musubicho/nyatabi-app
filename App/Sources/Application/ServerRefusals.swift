import Foundation
import LedgerPersistence
import LedgerSync

// The app-wide half of the request-level interceptor: RelayClient hands every coded refusal here (HTTP and the agent socket),
// and the codes that mean the same thing on every screen are handled once. Screens handle only what concerns them, and every
// coded error shows its code under the message (NetworkFailure.withCode, AgentFailure "server:<CODE>").
@MainActor
enum ServerRefusals {
    static func watch() {
        AppServices.relay.onRefusal { refusal in Task { @MainActor in handle(refusal.code) } }
    }

    static func handle(_ code: String) {
        switch ServerErrorCode(rawValue: code) {
        case .aiConsentRequired?, .aiConsentChanged?:
            // The stored grant is stale (withdrawn on another device, or the receivers changed): forget it and ask again now.
            // A screen waiting on consent (withAIConsent) joins this same sheet and retries once it is allowed.
            AIPrivacy.shared.forgetCloudGrant()
            Task { _ = try? await AIPrivacy.shared.authorizeFromTop() }
        default:
            break
        }
    }
}
