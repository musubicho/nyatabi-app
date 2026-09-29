import AgentClient
import Foundation
import LedgerDomain
import LedgerSync
import Observation
import SwiftUI

@MainActor @Observable
final class CreateLedgerAssistant {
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
    private(set) var proposal: LedgerProposal?
    private(set) var revision = 0
    private var task: Task<Void, Never>?
    private var snapshot = AgentSnapshot()
    private var cloudHistory = Data("[]".utf8)
    private let conversationId = EntityID()

    func send(_ text: String, current: NewLedgerInput, knowsMe: Bool) {
        guard !isRunning else { return }
        messages.append(Message(isUser: true, text: text))
        messages.append(Message(isUser: false, text: ""))
        if let reason = AISource.unavailableReason {
            reply = "\(reason)；你也可以直接填写表单。"
            return
        }
        isRunning = true
        reply = ""
        proposal = nil
        if AISource.isCloud { return sendToCloud(text, current: current, knowsMe: knowsMe) }
        let settings = AgentSettings.load()
        task = Task {
            var session: HarnessSession?
            defer { isRunning = false; task = nil }
            do {
                let model = try settings.configuration(conversationId: conversationId, systemPrompt: "").model
                let runtime = try HarnessSession(model: model, apiKey: settings.apiKey, ports: { _, _, _ in
                    throw AgentError.invalidResponse("The ledger form assistant has no store")
                }, onEvent: { [weak self] event in
                    switch event {
                    case .ledgerDraft(let data): try await self?.receive(try JSONDecoder().decode(LedgerProposal.self, from: data))
                    case .agent(let event): if case .textDelta(_, let delta) = event.kind { await self?.append(delta) }
                    }
                })
                session = runtime
                let (result, history) = try await runtime.assistLedgerForm(
                    conversationID: conversationId.description, knowsMe: knowsMe, form: try JSONEncoder().encode(current), text: text,
                    history: snapshot, environment: HarnessEnvironment(actorId: AppServices.store.actorId.description))
                try Task.checkCancellation()
                switch result {
                case .complete:
                    snapshot = history
                    settleComplete()
                case .failed(let message): settleFailed(message)
                case .aborted: settleStopped()
                }
            } catch is CancellationError {
                settleStopped()
            } catch {
                settleFailed(error.localizedDescription)
            }
            await session?.close()
        }
    }

    func stop() { task?.cancel() }

    private func sendToCloud(_ text: String, current: NewLedgerInput, knowsMe: Bool) {
        task = Task {
            defer { isRunning = false; task = nil }
            do {
                let env = AISource.cloudContext()
                let frame: [String: Any] = [
                    "type": "ledgerForm.start", "text": text, "knowsMe": knowsMe,
                    "form": try JSONSerialization.jsonObject(with: JSONEncoder().encode(current)),
                    "history": try JSONSerialization.jsonObject(with: cloudHistory),
                    "env": ["locale": env.locale, "timeZone": env.timeZone, "actorId": env.actorId.description],
                ]
                var outcome: (String, String?) = ("aborted", nil)
                for try await frame in try await AppServices.agentSocket.ledgerForm(try JSONSerialization.data(withJSONObject: frame)) {
                    try Task.checkCancellation()
                    let raw = try JSONSerialization.jsonObject(with: frame.raw) as? [String: Any] ?? [:]
                    if frame.type == "ledgerForm.settled" {
                        outcome = (frame.result?.status ?? "failed", frame.result?.error)
                        if let history = raw["history"] { cloudHistory = try JSONSerialization.data(withJSONObject: history) }
                    } else if let draft = (raw["event"] as? [String: Any])?["draft"] {
                        try receive(try JSONDecoder().decode(LedgerProposal.self, from: JSONSerialization.data(withJSONObject: draft)))
                    } else if frame.event?.type == "text", let delta = frame.event?.delta {
                        append(delta)
                    }
                }
                switch outcome {
                case ("complete", _): settleComplete()
                case ("failed", let message): settleFailed(message ?? "运行失败")
                default: settleStopped()
                }
            } catch is CancellationError {
                settleStopped()
            } catch {
                settleFailed(error.localizedDescription)
            }
        }
    }

    private func settleComplete() {
        if proposal != nil { revision += 1 }
        if reply.isEmpty { reply = proposal == nil ? "请补充想创建的账本信息。" : "已填入表单，可以继续修改或点击创建。" }
    }

    private func settleFailed(_ message: String) {
        proposal = nil
        reply = "未修改表单：\(message)"
    }

    private func settleStopped() {
        proposal = nil
        reply = "已停止，表单未修改。"
    }

    private func receive(_ value: LedgerProposal) throws {
        try Task.checkCancellation()
        guard isRunning, task?.isCancelled == false else { throw CancellationError() }
        proposal = value
    }

    private func append(_ delta: String) {
        guard isRunning, task?.isCancelled == false else { return }
        reply += delta
    }
}

struct LedgerFormComposer: UIViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    var isRunning: Bool
    var showsConversation: Bool
    var onFocus: () -> Void
    var onSend: (String, ChatSendOrigin?) -> Void
    var onStop: () -> Void

    final class Coordinator {
        var wasShowingConversation = false
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> ChatComposerView { ChatComposerView() }

    func updateUIView(_ view: ChatComposerView, context: Context) {
        view.showsAttachments = false
        view.placeholder = "描述这次旅行，帮你填账本…"
        view.text = text
        view.isStreaming = isRunning
        view.onFocusChange = { focused in
            if focused { DispatchQueue.main.async { onFocus() } }
        }
        if context.coordinator.wasShowingConversation && !showsConversation { view.focusInput(false) }
        context.coordinator.wasShowingConversation = showsConversation
        view.onTextChange = { text = $0 }
        view.onSend = { [weak view] text in onSend(text, view?.sendOrigin()) }
        view.onStop = onStop
        view.onHeightChange = { [weak view] in
            guard let view else { return }
            let measured = view.intrinsicContentSize.height
            DispatchQueue.main.async { if abs(height - measured) > 0.5 { height = measured } }
        }
    }
}
