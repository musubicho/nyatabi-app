import AgentClient
import Foundation
import LedgerDomain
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
    private let conversationId = EntityID()

    func send(_ text: String, current: NewLedgerInput, knowsMe: Bool) {
        guard !isRunning else { return }
        messages.append(Message(isUser: true, text: text))
        messages.append(Message(isUser: false, text: ""))
        let settings = AgentSettings.load()
        guard settings.isConfigured else {
            reply = "请先在设置中配置 AI；你也可以直接填写表单。"
            return
        }
        isRunning = true
        reply = ""
        proposal = nil
        task = Task {
            var session: AgentSession?
            defer { isRunning = false; task = nil }
            do {
                let tool = AgentTool(name: Self.toolName, label: Self.toolLabel, description: Self.toolDescription,
                    parameters: try JSONDecoder().decode(AgentValue.self, from: Data(LedgerProposal.inputSchema.utf8))) { [weak self] call in
                    let data = try JSONEncoder().encode(call.arguments)
                    let proposal: LedgerProposal
                    do { proposal = try LedgerProposal.decode(String(decoding: data, as: UTF8.self)) }
                    catch { throw AgentToolError(error.localizedDescription) }
                    try Task.checkCancellation()
                    try await self?.receive(proposal)
                    return AgentToolResult(content: [.text(Self.toolResultText)])
                }
                let runtime = try AgentSession(
                    configuration: settings.configuration(conversationId: conversationId, systemPrompt: Self.prompt(knowsMe: knowsMe)),
                    snapshot: snapshot, tools: [tool], onEvent: { [weak self] event in
                        if case .textDelta(_, let delta) = event.kind { await self?.append(delta) }
                    })
                session = runtime
                let result = try await runtime.prompt(try Self.input(current: current, text: text))
                try Task.checkCancellation()
                switch result {
                case .complete:
                    snapshot = await runtime.snapshot()
                    if proposal != nil { revision += 1 }
                    if reply.isEmpty { reply = proposal == nil ? "请补充想创建的账本信息。" : "已填入表单，可以继续修改或点击创建。" }
                case .failed(let message):
                    proposal = nil
                    reply = "未修改表单：\(message)"
                case .aborted:
                    proposal = nil
                    reply = "已停止，表单未修改。"
                }
            } catch is CancellationError {
                proposal = nil
                reply = "已停止，表单未修改。"
            } catch {
                proposal = nil
                reply = "未修改表单：\(error.localizedDescription)"
            }
            await session?.close()
        }
    }

    static let toolName = "fill_ledger_form"
    static let toolLabel = "填写账本表单"
    static let toolDescription = "填写当前账本草稿的完整字段，保留用户已有填写内容。不会保存账本。"
    nonisolated static let toolResultText = "草稿已准备好，用户确认创建后才会保存。"

    static func prompt(knowsMe: Bool) -> String {
        """
        你是新建账本表单的填写助手，只处理当前尚未提交的账本草稿。
        用户描述旅行或聚会时，通过 fill_ledger_form 填写表单；用户要求修改时保留未提及的现有字段。
        工具只填写草稿，账本要由用户点击“创建”才会保存。不要声称已经创建，不要记录消费或操作其他账本。
        members 只包含同行者，不含用户本人。\(knowsMe ? "系统已认识用户，不要修改 myName。" : "尚不知道用户称呼，不要编造 myName；缺少时可以简短询问。")
        不确定的信息不要编造。表单日期使用 yyyy-MM-dd，当前日期：\(Date.now.formatted(date: .numeric, time: .omitted))。
        回复简短，用中文说明填写结果或询问缺少的信息。
        """
    }

    static func input(current: NewLedgerInput, text: String) throws -> String {
        let context = String(decoding: try JSONEncoder().encode(current), as: UTF8.self)
        return "当前表单（以此为准，可能经过手动修改）：\n\(context)\n\n用户要求：\n\(text)"
    }

    func stop() { task?.cancel() }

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
