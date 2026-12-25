import Foundation

public enum AgentStoreError: Error, Equatable, Sendable, LocalizedError, CustomNSError {
    // Codes reach exported diagnostics. Append new reasons; never renumber.
    public enum Reason: Int, Sendable {
        case conversationRunning = 1, receiptReading, runnerSend, runnerRetry, runnerRestart
        case inactiveRun, textCommitted, finishUnknownRun, finishNotRunning, loadContextRun, compactionRun
        case sealRun, sealLatestRequest, sealSessionChanged, handOffRun, historyRun, pauseRun, pauseGeneration, cloudContinueRun
        case handOffPaused, eventRun
        case restartNotLatest, resumeStatus, resumeNotLatest, executionBoundary, restartUnsupported, retryNoUserMessage
        case emptyMessage, emptyRestart, checkpointId, checkpointRole, checkpointToolCall, checkpointUncommittedResult
        case finishStatus, conversationMissing, transcriptVersion, resultOrder, unansweredCall, commitNotPending
        case readTool, nearbyTool, historyVersion, jsonObject, imageReference, messageRole, assistantFields
        case toolResultFields, userContent, toolCallFields, duplicateToolCall
        case messageId, sealRequest, sealSession, outcomeKind, commitFields
        case portArguments, portString, portObject, portCheckpointIds, portMethod
        case capsuleOps, capsuleSeal, capsuleCheckpoint, capsuleCommit, capsuleOp
        case receiptNotReadable, receiptPages, attachments, imageDigest, imageMissing
        case requirementLedgerId, requirementMethod, confirmedReceiptPages
        case joinedLedgerMissing, receiptEncoding, receiptDecoding
        case groupPhotoReference, groupPhotoDigest
        case choiceAnswer
        case photosNotUploaded, messageAlreadySent
        case resolvedPlaces
    }

    case busy(Reason), staleRun(Reason), invalidMessage(Reason), identityConflict, needsRecovery, cannotResume(Reason)

    public static var errorDomain: String { "LedgerPersistence.AgentStoreError" }

    public var errorCode: Int {
        switch self {
        case .busy(let reason): 1000 + reason.rawValue
        case .staleRun(let reason): 2000 + reason.rawValue
        case .invalidMessage(let reason): 3000 + reason.rawValue
        case .identityConflict: 4
        case .needsRecovery: 5
        case .cannotResume(let reason): 6000 + reason.rawValue
        }
    }

    public var errorDescription: String? {
        switch self {
        case .busy: String(localized: "The last message is still being handled. Please wait a moment.", bundle: .module)
        case .staleRun: String(localized: "Something went wrong with this conversation. Please try again.", bundle: .module)
        case .invalidMessage: String(localized: "Something went wrong with this conversation. Please try again.", bundle: .module)
        case .identityConflict: String(localized: "Something went wrong with this conversation. Please try again.", bundle: .module)
        case .needsRecovery: String(localized: "The last message wasn't finished. Please retry it first.", bundle: .module)
        case .cannotResume: String(localized: "Something went wrong with this conversation. Please try again.", bundle: .module)
        }
    }
}
