import Foundation
import LedgerDomain
import LedgerPersistence
import UIKit

// What tools.run reaches in the app: every operation of Packages/Harness/src/app/catalog.json that the app runs itself (direct ones, and
// confirm ones with the generic card), on the store and not on a screen, so it works with the screen closed. A direct operation returns
// what undoing it takes; the store keeps it on the message and the record line offers it until the next message.
struct OperationContext {
    let store: LedgerStore
    let ledgerId: EntityID?
    // The chat page the request came from, for the system UI an app-layer operation needs (a permission, the share sheet).
    weak var presenter: UIViewController?

    func ledger() throws -> Ledger {
        guard let ledgerId, let ledger = try store.writer.read({ try Ledger.fetchOne($0, key: ledgerId.description) }), ledger.deletedAt == nil else {
            throw OperationError.noLedger
        }
        return ledger
    }
}

struct OperationOutcome {
    // English, for the model; line is the user's language, for the record row.
    let summary: String
    let line: String
    var result: [String: Any] = [:]
    var undo: [String: Any]?
}

struct Operation {
    enum Layer { case data, app }
    let layer: Layer
    let run: @MainActor (_ args: [String: Any], _ context: OperationContext) async throws -> OperationOutcome
    var undo: (@MainActor (_ record: [String: Any], _ context: OperationContext) async throws -> Void)?
}

// Codes reach exported diagnostics; never renumber.
enum OperationError: LocalizedError, CustomNSError, Equatable {
    case unknown(String)
    // Reasons are localization keys: the row shows them in the user's language, the model reads them in English (english).
    case invalid(String.LocalizationValue)
    case noLedger
    case noPresenter
    case changedSince
    case nothingToDo(String.LocalizationValue)
    // A reason another part of the app already worded (its error's own description).
    case failed(String)

    static var errorDomain: String { "Nyatabi.OperationError" }
    var errorCode: Int {
        switch self {
        case .unknown: 1
        case .invalid: 2
        case .noLedger: 3
        case .noPresenter: 4
        case .changedSince: 5
        case .nothingToDo: 6
        case .failed: 7
        }
    }
    // What the model reads: prompts and tool results are English whatever the user's language.
    var english: String {
        switch self {
        case .unknown(let id): "This version of the app can't run \(id); the user needs to update the app."
        case .invalid(let reason), .nothingToDo(let reason): String(localized: reason, bundle: Self.english)
        case .failed(let reason): reason
        case .noLedger: "This ledger is no longer available."
        case .noPresenter: "This needs the chat open on screen (a permission prompt); ask the user to open the chat and try again."
        case .changedSince: "It has changed since, so it can't be undone."
        }
    }

    var errorDescription: String? {
        switch self {
        case .unknown(let id): String(localized: "This version of the app can't do “\(id)”. Update the app.")
        case .invalid(let reason): String(localized: reason)
        case .failed(let reason): reason
        case .noLedger: String(localized: "This ledger is no longer here.")
        case .noPresenter: String(localized: "Open the chat to do this.")
        case .changedSince: String(localized: "It has changed since, so it can't be undone here.")
        case .nothingToDo(let reason): String(localized: reason)
        }
    }

    // The source language's strings; a key with no entry there is its own English text.
    private static let english = Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
}

@MainActor
enum OperationRegistry {
    static let operations: [String: Operation] = [ledgerOperations, memberOperations, settingsOperations, moneyOperations, planOperations, appOperations]
        .reduce(into: [:]) { all, table in all.merge(table) { first, _ in first } }

    static var ids: Set<String> { Set(operations.keys) }

    static func run(_ id: String, args: [String: Any], context: OperationContext) async throws -> OperationOutcome {
        guard let operation = operations[id] else { throw OperationError.unknown(id) }
        if operation.layer == .app, context.presenter == nil { throw OperationError.noPresenter }
        return try await operation.run(args, context)
    }

    // The harness port operations/run: [request, toolCallId] in; { summary, line, result, undo } or { error } out. A refusal is the
    // script's to read, never a failed turn.
    static func port(_ arguments: Data, store: LedgerStore, excludedLedgerIds: Set<String>, presenter: UIViewController?) async -> Data {
        var call: String?
        do {
            guard let request = (try JSONSerialization.jsonObject(with: arguments) as? [Any])?.first as? [String: Any], let id = request["id"] as? String,
                  let args = request["args"] as? [String: Any] else { throw OperationError.invalid("The request can't be read.") }
            call = request["call"] as? String
            // The same call again (a recovered turn reruns its script): answer what it did, don't do it twice.
            if let call, let done = try store.operationRunReply(callId: call) { return Data(done.utf8) }
            let ledgerId = request["ledgerId"] as? String
            if let ledgerId, excludedLedgerIds.contains(ledgerId) { throw OperationError.noLedger }
            let context = OperationContext(store: store, ledgerId: ledgerId.flatMap(EntityID.init), presenter: presenter)
            let outcome = try await run(id, args: args, context: context)
            let reply = try JSONSerialization.data(withJSONObject: ["summary": outcome.summary, "line": outcome.line, "result": outcome.result,
                                                                    "undo": outcome.undo ?? NSNull()])
            if let call { try store.recordOperationRun(callId: call, reply: String(decoding: reply, as: UTF8.self)) }
            return reply
        } catch {
            let text = (error as? OperationError)?.english ?? error.localizedDescription
            return (try? JSONSerialization.data(withJSONObject: ["error": text])) ?? Data(#"{"error":"The operation failed."}"#.utf8)
        }
    }

    // The user confirmed a generic card: run it now, then record what it said on the card.
    // Returns what ran, so the page can offer the operation's own undo for a moment, as the screen that does it would.
    @discardableResult
    static func confirm(messageId: EntityID, store: LedgerStore, ledgerId: EntityID?, presenter: UIViewController?) async throws -> (id: String, outcome: OperationOutcome) {
        let stored = try store.pendingOperationProposal(messageId: messageId)
        let outcome = try await run(stored.id, args: stored.args, context: OperationContext(store: store, ledgerId: ledgerId, presenter: presenter))
        try store.acceptOperationProposal(messageId: messageId, summary: outcome.summary, line: outcome.line, result: outcome.result)
        return (stored.id, outcome)
    }

    // An operation's undo on its own record, without a message (the toast after a confirmed card).
    static func revert(_ id: String, record: [String: Any], context: OperationContext) async throws {
        guard let undo = operations[id]?.undo else { throw OperationError.unknown(id) }
        try await undo(record, context)
    }

    // Undo from the record row: the store gives the undo to one taker, then the operation's own undo checks nothing changed since.
    static func undo(messageId: EntityID, store: LedgerStore, ledgerId: EntityID?, presenter: UIViewController?) async throws {
        let stored = try store.beginOperationUndo(messageId: messageId)
        do {
            guard let undo = operations[stored.id]?.undo, let record = stored.undo as? [String: Any] else { throw OperationError.unknown(stored.id) }
            try await undo(record, OperationContext(store: store, ledgerId: ledgerId, presenter: presenter))
        } catch {
            try? store.failOperationUndo(messageId: messageId, reason: error.localizedDescription)
            throw error
        }
    }
}
