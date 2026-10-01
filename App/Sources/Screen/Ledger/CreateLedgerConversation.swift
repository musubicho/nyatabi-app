import LedgerDomain
import SwiftUI

struct CreateLedgerConversation: View {
    var assistant: CreateLedgerAssistant
    var isTrip: Bool
    var datesIgnored: Bool
    @Binding var pendingSend: (id: EntityID, origin: ChatSendOrigin)?
    @Binding var height: CGFloat
    var onCollapse: () -> Void
    var onSignedIn: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    HStack {
                        Text("只帮你填写这份账本")
                        Spacer()
                        Button(action: onCollapse) {
                            Image(systemName: "chevron.down").padding(10)
                        }
                        .accessibilityLabel("收起对话")
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    if assistant.messages.isEmpty {
                        Text(isTrip ? "告诉我去哪、几天、和谁，我来帮你填写。" : "告诉我记什么、和谁一起，我来帮你填写。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 12)
                    }
                    ForEach(assistant.messages) { message in
                        if message.isUser {
                            SendingUserBubble(text: message.text,
                                origin: pendingSend?.id == message.id ? pendingSend?.origin : nil,
                                onLand: { if pendingSend?.id == message.id { pendingSend = nil } })
                        } else if pendingSend == nil || message.id != assistant.messages.last?.id {
                            reply(message.text)
                        }
                    }
                    if datesIgnored && !assistant.isRunning {
                        Text("账本没有日期，要建旅行请用「新旅行」")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("create-dates-ignored")
                    }
                    if assistant.pendingSignIn != nil {
                        AISignInPanel(context: .form, onManual: onCollapse, onSignedIn: onSignedIn)
                            .padding(Spacing.l)
                            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                    }
                    if assistant.revision > 0 && !assistant.isRunning && pendingSend == nil {
                        Button(action: onCollapse) {
                            Label("查看已填写的表单", systemImage: "checkmark.circle.fill")
                        }
                        .buttonStyle(.bordered)
                        .padding(.top, 4)
                    }
                    Color.clear.frame(height: 1).id("latest-message")
                }
                .font(.body)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: assistant.messages.last?.text) { _, _ in
                proxy.scrollTo("latest-message", anchor: .bottom)
            }
        }
    }

    private func reply(_ text: String) -> some View {
        HStack(alignment: .bottom) {
            Group {
                if text.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在整理…").foregroundStyle(.secondary)
                    }
                } else {
                    Text(text).textSelection(.enabled)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
            Spacer(minLength: 48)
        }
    }
}
