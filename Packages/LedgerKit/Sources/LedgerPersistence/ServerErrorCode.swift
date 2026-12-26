import Foundation

// Every code the server puts in `{ "error": { "code" } }`. Mirrors Server/src/common/errors/app-error-code.ts;
// Server/test/client-error-codes.spec.ts fails when a code is added on one side only.
public enum ServerErrorCode: String, CaseIterable, Sendable {
    case actionIdConflict = "ACTION_ID_CONFLICT"
    case adminUnavailable = "ADMIN_UNAVAILABLE"
    case agentDisabled = "AGENT_DISABLED"
    case agentBusy = "AGENT_BUSY"
    case agentCannotResume = "AGENT_CANNOT_RESUME"
    case agentStaleExecution = "AGENT_STALE_EXECUTION"
    case agentContextMiss = "AGENT_CONTEXT_MISS"
    case agentBlobMissing = "AGENT_BLOB_MISSING"
    case aiQuotaExceeded = "AI_QUOTA_EXCEEDED"
    case aiConsentRequired = "AI_CONSENT_REQUIRED"
    case aiConsentChanged = "AI_CONSENT_CHANGED"
    case badRequest = "BAD_REQUEST"
    case agentForbidden = "AGENT_FORBIDDEN"
    case appleRevokeFailed = "APPLE_REVOKE_FAILED"
    case cardNotPending = "CARD_NOT_PENDING"
    case chatBusy = "CHAT_BUSY"
    case chatForbidden = "CHAT_FORBIDDEN"
    case chatStale = "CHAT_STALE"
    case clientUpgradeRequired = "CLIENT_UPGRADE_REQUIRED"
    case deviceBound = "DEVICE_BOUND"
    case deviceExists = "DEVICE_EXISTS"
    case deviceUnbound = "DEVICE_UNBOUND"
    case inviteGone = "INVITE_GONE"
    case locateThrottled = "LOCATE_THROTTLED"
    case locateLimitReached = "LOCATE_LIMIT_REACHED"
    case feedbackLimitReached = "FEEDBACK_LIMIT_REACHED"
    case nearbyThrottled = "NEARBY_THROTTLED"
    case notMember = "NOT_MEMBER"
    case notOwner = "NOT_OWNER"
    case ledgerCompleted = "LEDGER_COMPLETED"
    case groupUnavailable = "GROUP_UNAVAILABLE"
    case pollClosed = "POLL_CLOSED"
    case pollNotOwner = "POLL_NOT_OWNER"
    case pollLimit = "POLL_LIMIT"
    case pollProRequired = "POLL_PRO_REQUIRED"
    case membershipRemoved = "MEMBERSHIP_REMOVED"
    case cloudSyncOff = "CLOUD_SYNC_OFF"
    case payloadTooLarge = "PAYLOAD_TOO_LARGE"
    case rateLimited = "RATE_LIMITED"
    case storageFull = "STORAGE_FULL"
    case sessionStale = "SESSION_STALE"
    case unauthorized = "UNAUTHORIZED"
    case invalidTransaction = "INVALID_TRANSACTION"
    case subscriptionOwned = "SUBSCRIPTION_OWNED"
    case httpError = "HTTP_ERROR"
    case internalError = "INTERNAL_ERROR"
    case notFound = "NOT_FOUND"
    case forbidden = "FORBIDDEN"
    case validationFailed = "VALIDATION_FAILED"
}

extension ServerErrorCode {
    // What the user reads when the screen has no better words for this code.
    public var message: String {
        switch self {
        case .actionIdConflict:
            String(localized: "This change conflicts with one already saved. Refresh and try again.", bundle: .module)
        case .adminUnavailable:
            String(localized: "This feature isn't available right now.", bundle: .module)
        case .agentDisabled:
            String(localized: "AI isn't available right now. You can still record expenses manually.", bundle: .module)
        case .agentBusy:
            String(localized: "AI is busy right now. Please try again in a moment.", bundle: .module)
        case .agentCannotResume:
            String(localized: "This reply can't continue because the AI model changed. Send your message again.", bundle: .module)
        case .agentStaleExecution:
            String(localized: "This reply was continued somewhere else.", bundle: .module)
        case .agentContextMiss:
            String(localized: "The conversation got out of step with the server. Please try again.", bundle: .module)
        case .agentBlobMissing:
            String(localized: "A photo didn't reach the server. Please try again.", bundle: .module)
        case .aiQuotaExceeded:
            String(localized: "Not enough AI points", bundle: .module)
        case .aiConsentRequired:
            String(localized: "Allow AI data sharing in Settings → Privacy before using AI. You can still record expenses manually.", bundle: .module)
        case .aiConsentChanged:
            String(localized: "The AI service changed. Review its data sharing details and try again.", bundle: .module)
        case .badRequest:
            String(localized: "The server couldn't read this request. Update Nyatabi or try again.", bundle: .module)
        case .agentForbidden:
            String(localized: "AI isn't available for this account.", bundle: .module)
        case .appleRevokeFailed:
            String(localized: "Apple can't finish deleting the account right now. Please try again later.", bundle: .module)
        case .cardNotPending:
            String(localized: "This card was already accepted or dismissed.", bundle: .module)
        case .chatBusy:
            String(localized: "This chat is replying on another device. Try again when it finishes.", bundle: .module)
        case .chatForbidden:
            String(localized: "That device isn't signed in to this account.", bundle: .module)
        case .chatStale:
            String(localized: "This chat has newer messages. Wait for it to sync and try again.", bundle: .module)
        case .clientUpgradeRequired:
            String(localized: "Update Nyatabi to keep using online features.", bundle: .module)
        case .deviceBound:
            String(localized: "This device is signed in to another account", bundle: .module)
        case .deviceExists:
            String(localized: "This device is already registered. Please try again.", bundle: .module)
        case .deviceUnbound, .unauthorized:
            String(localized: "Sign-in expired. Please sign in again.", bundle: .module)
        case .inviteGone:
            String(localized: "This invite has expired. Ask them to share it again.", bundle: .module)
        case .locateThrottled:
            String(localized: "This companion was just asked. Try again in a few seconds.", bundle: .module)
        case .feedbackLimitReached:
            String(localized: "You've sent today's problem reports. Try again tomorrow.", bundle: .module)
        case .locateLimitReached:
            String(localized: "This companion was asked too often today. Showing the last location.", bundle: .module)
        case .nearbyThrottled:
            String(localized: "Too many nearby searches. Try again in a minute.", bundle: .module)
        case .notMember:
            String(localized: "You're not a member of this ledger.", bundle: .module)
        case .notOwner:
            String(localized: "Only the ledger owner can do this.", bundle: .module)
        case .ledgerCompleted:
            String(localized: "This ledger is marked done and can't be changed.", bundle: .module)
        case .groupUnavailable:
            String(localized: "Group chat is only available on trips.", bundle: .module)
        case .pollClosed:
            String(localized: "This poll has closed", bundle: .module)
        case .pollNotOwner:
            String(localized: "Only the person who started this poll can do this.", bundle: .module)
        case .pollLimit:
            String(localized: "A poll holds at most 8 options", bundle: .module)
        case .pollProRequired:
            String(localized: "Adding places needs Nyatabi Pro", bundle: .module)
        case .membershipRemoved:
            String(localized: "You're no longer a member of this ledger.", bundle: .module)
        case .cloudSyncOff:
            String(localized: "Turn on Cloud Sync in Settings to continue.", bundle: .module)
        case .payloadTooLarge:
            String(localized: "This upload is too large. Please choose a smaller file.", bundle: .module)
        case .rateLimited:
            String(localized: "Too many requests. Please wait a moment and try again.", bundle: .module)
        case .storageFull:
            String(localized: "Photo storage for this account is full.", bundle: .module)
        case .sessionStale:
            String(localized: "Sign in with Apple again to continue.", bundle: .module)
        case .invalidTransaction:
            String(localized: "The App Store purchase couldn't be verified. Please try again.", bundle: .module)
        case .subscriptionOwned:
            String(localized: "This purchase belongs to another account.", bundle: .module)
        case .httpError, .internalError:
            String(localized: "The service is temporarily unavailable. Please try again later.", bundle: .module)
        case .notFound:
            String(localized: "This item is no longer available. Refresh and try again.", bundle: .module)
        case .forbidden:
            String(localized: "You don't have permission to complete this action.", bundle: .module)
        case .validationFailed:
            String(localized: "The server couldn't accept this change. Update Nyatabi or try again.", bundle: .module)
        }
    }

    // Copy for any code string; an unknown code still reads as a failure and keeps its code for diagnosis.
    public static func message(for code: String) -> String {
        ServerErrorCode(rawValue: code)?.message ?? String(localized: "Couldn't complete this request. Please try again.", bundle: .module)
    }

    // The line under a failure that names the server's code, so a report or a screenshot says what went wrong.
    public static func codeLine(_ code: String) -> String {
        String(localized: "Error code: \(code)", bundle: .module)
    }
}

// An error that carries the server's code: messages show it under their text, and exported diagnostics record it
// (through `errorUserInfo[ServerErrorCode.userInfoKey]` on a `CustomNSError`).
public protocol ServerCodedError: Error {
    var serverCode: String? { get }
}

extension ServerErrorCode {
    // Read by NetworkDiagnostics, which cannot import this module; keep the two strings equal.
    public static let userInfoKey = "NyatabiServerCode"
}
