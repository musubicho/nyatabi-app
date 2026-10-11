import AgentClient
import Foundation
import LedgerDomain
import LedgerPersistence
import LedgerSync
import Observation
import SwiftUI

typealias CreateLedgerAssistant = FormAssistant<LedgerProposal>

@MainActor @Observable
final class FormAssistant<Draft: Decodable & Sendable> {
    enum Kind: String { case ledger, plan }

    let kind: Kind
    private(set) var isRunning = false
    struct Message: Identifiable {
        let id = EntityID()
        let isUser: Bool
        var text: String
    }
    private(set) var messages: [Message] = []
    private var reply: String {
        get { messages.last?.text ?? "" }
        set { if !messages.isEmpty { messages[messages.count - 1].text = newValue } }
    }
    private(set) var proposal: Draft?
    private(set) var pendingSignIn: (text: String, images: [AgentImage])?
    private(set) var revision = 0
    private(set) var offersUpgrade = false
    private(set) var offersImageCredits = false
    private var task: Task<Void, Never>?
    private var snapshot = AgentSnapshot()
    private let conversationId = EntityID()

    init(kind: Kind = .ledger) { self.kind = kind }

    func send(_ text: String, current: some Encodable, knowsMe: Bool, trip: [String: String] = [:], images: [AgentImage] = []) {
        guard !isRunning else { return }
        messages.append(Message(isUser: true, text: text))
        if AISource.needsSignIn { return pendingSignIn = (text, images) }
        run(text, current: current, knowsMe: knowsMe, trip: trip, images: images)
    }

    func resumeAfterSignIn(current: some Encodable, knowsMe: Bool, trip: [String: String] = [:]) {
        guard let pending = pendingSignIn else { return }
        pendingSignIn = nil
        run(pending.text, current: current, knowsMe: knowsMe, trip: trip, images: pending.images)
    }

    func dismissSignIn() { pendingSignIn = nil }

    private func run(_ text: String, current: some Encodable, knowsMe: Bool, trip: [String: String], images: [AgentImage]) {
        offersUpgrade = false
        offersImageCredits = false
        messages.append(Message(isUser: false, text: ""))
        if let reason = AISource.unavailableReason {
            reply = String(localized: "\(reason) You can also fill in the form yourself.")
            return
        }
        isRunning = true
        reply = ""
        proposal = nil
        let form: Data
        do { form = try JSONEncoder().encode(current) } catch { return settleFailed(NetworkFailure.message(error)) }
        let cloud = AISource.isCloud ? CloudAgent(store: AppServices.store) : nil
        let runId = EntityID(), turnId = EntityID()
        task = Task {
            let permission = AIPrivacy.shared.register { [weak self] in self?.stop() }
            defer { AIPrivacy.shared.unregister(permission) }
            var session: HarnessSession?
            defer {
                isRunning = false; task = nil
                if cloud != nil { Task { await BillingModel.shared.refresh() } }
            }
            var status = "aborted"
            do {
                guard try await AIPrivacy.shared.authorizeFromTop() else { throw CancellationError() }
                let ports: HarnessSession.Ports = { _, _, _ in throw AgentError.invalidResponse("The ledger form assistant has no store") }
                let onEvent: @Sendable (HarnessEvent) async throws -> Void = { [weak self] event in
                    switch event {
                    case .ledgerDraft(let data), .planDraft(let data): try await self?.receive(try JSONDecoder().decode(Draft.self, from: data))
                    case .agent(let event): if case .segment(_, _, let segment) = event.kind { await self?.append(segment) }
                    case .compaction, .memoryUsed, .retrying, .receiptDraft, .expenseDraft: break
                    }
                }
                let runtime: HarnessSession
                if let cloud {
                    runtime = try await cloud.session(runId: runId, conversationId: conversationId, turnId: turnId, ports: ports, onEvent: onEvent)
                } else {
                    let (model, apiKey) = try await LocalAgent.credentials(conversationId: conversationId)
                    runtime = try HarnessSession(model: model, apiKey: apiKey, authorizeHTTPRequest: try await AIPrivacy.shared.requestAuthorization(),
                                                 ports: ports, onEvent: onEvent)
                }
                session = runtime
                let (result, history) = try await runtime.assistLedgerForm(
                    conversationID: conversationId.description, knowsMe: knowsMe, form: form, text: text,
                    history: snapshot, environment: HarnessEnvironment(actorId: AppServices.store.actorId.description, locale: .reply),
                    kind: kind.rawValue, trip: trip, images: images.map { ($0.mimeType, $0.data) })
                try Task.checkCancellation()
                switch result {
                case .complete:
                    status = "complete"
                    snapshot = history
                    settleComplete()
                case .failed(let message):
                    status = "failed"
                    settleFailed(cloud.map { cloudFailure($0, message) } ?? message)
                case .aborted: settleStopped()
                case .requiresExecutionLocation: throw AgentError.invalidResponse("Unexpected execution boundary")
                }
            } catch is CancellationError {
                settleStopped()
            } catch {
                status = "failed"
                settleFailed(NetworkFailure.message(error))
            }
            await session?.close()
            // Photos are reserved per turn; settling releases them when the model never answered instead of holding them for 15 minutes.
            if cloud != nil, !images.isEmpty, let token = AISource.sessionToken {
                _ = try? await AppServices.relay.finishTurn(sessionToken: token, turnId: turnId, runId: runId, status: status, ledgerId: nil,
                                                            locale: Locale.reply.identifier(.bcp47), timeZone: TimeZone.current.identifier, memoryJob: nil)
            }
        }
    }

    func stop() { task?.cancel() }

    private func cloudFailure(_ cloud: CloudAgent, _ message: String) -> String {
        let code = cloud.failure(message)
        offersImageCredits = cloud.imageQuota != nil
        offersUpgrade = offersImageCredits || cloud.quota?.isPro == false
        return code
    }

    private func settleComplete() {
        if proposal != nil { revision += 1 }
        guard reply.isEmpty else { return }
        switch kind {
        case .ledger: reply = proposal == nil ? String(localized: "Tell me more about the ledger you want to create.") : String(localized: "Filled in the form. Keep editing or tap Create.")
        case .plan: reply = proposal == nil ? String(localized: "Describe the plan to add, or send a screenshot.") : String(localized: "Filled in the form. Check it and tap Add.")
        }
    }

    private func settleFailed(_ message: String) {
        LocalAgent.recover(from: message)
        proposal = nil
        reply = String(localized: "The form wasn't changed: \(AgentFailure.text(message))")
    }

    private func settleStopped() {
        proposal = nil
        reply = String(localized: "Stopped. The form wasn't changed.")
    }

    private func receive(_ value: Draft) throws {
        try Task.checkCancellation()
        guard isRunning, task?.isCancelled == false else { throw CancellationError() }
        proposal = value
    }

    private func append(_ segment: String) {
        guard isRunning, task?.isCancelled == false else { return }
        reply += reply.isEmpty ? segment : "\n\n" + segment
    }
}

struct LedgerFormComposer: UIViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    var isRunning: Bool
    var showsConversation: Bool
    var showsEdgeFade = true
    var hidesPlaceholder = false
    var onFocus: () -> Void
    var onSend: (String, CGRect?) -> Void
    var onStop: () -> Void
    var placeholder: String
    var attachmentActions: [UIAction]?

    final class Coordinator {
        var wasShowingConversation = false
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> ChatComposerView { ChatComposerView() }

    func updateUIView(_ view: ChatComposerView, context: Context) {
        view.showsAttachments = attachmentActions != nil
        view.attachmentActions = attachmentActions.map { actions in { actions } }
        view.placeholder = placeholder
        view.showsEdgeFade = showsEdgeFade
        view.placeholderFadeDuration = 0.25 * FormAssistantMotion.scale
        view.hidesPlaceholder = hidesPlaceholder
        view.text = text
        view.isStreaming = isRunning
        view.onFocusChange = { focused in
            if focused { DispatchQueue.main.async { onFocus() } }
        }
        if context.coordinator.wasShowingConversation && !showsConversation { view.focusInput(false) }
        context.coordinator.wasShowingConversation = showsConversation
        view.onTextChange = { text = $0 }
        view.onSend = { [weak view] text in
            onSend(text, view.flatMap { view in view.sendOrigin().map { view.convert($0.frame, from: nil) } })
        }
        view.onStop = onStop
        view.onHeightChange = { [weak view] in
            guard let view else { return }
            let measured = view.intrinsicContentSize.height
            DispatchQueue.main.async { if abs(height - measured) > 0.5 { height = measured } }
        }
    }
}
