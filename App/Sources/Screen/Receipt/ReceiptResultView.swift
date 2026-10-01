import LedgerDomain
import LedgerPersistence
import SwiftUI

struct ReceiptResultState {
    enum Phase {
        case loading
        case recognizing
        case expense(Result<ProposalPreview, Error>)
        case booking(Result<BookingProposal, Error>, payment: Result<ProposalPreview, Error>?)
        case recorded(ProposalPreview)
        case planned(Plan)
        case failed(String?)
        case idle(String?)
        case notice(String)
        case signedOut

        var key: Int {
            switch self {
            case .loading: 0
            case .recognizing: 1
            case .expense: 2
            case .booking: 3
            case .recorded: 4
            case .planned: 5
            case .failed: 6
            case .idle: 7
            case .signedOut: 8
            case .notice: 9
            }
        }
    }

    var phase = Phase.loading
    var image: UIImage?
    var remote = false
    var planRow: ProposalPlanRow?
    var placeRow: ProposalPlaceRow?
    var myName: String?
    var canAct = true
    var canRecognize = true
    var busy = false
}

struct ReceiptResultView: View {
    var state = ReceiptResultState()
    var onZoom: () -> Void = {}
    var onAccept: () -> Void = {}
    var onEdit: () -> Void = {}
    var onRevise: () -> Void = {}
    var onRetry: () -> Void = {}
    var onManual: () -> Void = {}
    var onSignIn: () -> Void = {}
    var onOpenExpense: () -> Void = {}
    var onOpenPlan: () -> Void = {}
    var onSelectPlan: (Plan?) -> Void = { _ in }
    var onSelectPlace: (Candidate?) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isTall: Bool {
        switch state.phase {
        case .recognizing, .failed, .idle, .signedOut: true
        default: false
        }
    }

    private var isRecognizing: Bool {
        if case .recognizing = state.phase { true } else { false }
    }

    private var isExpense: Bool {
        if case .expense = state.phase { true } else { false }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.m) {
                ReceiptImageStrip(image: state.image, remote: state.remote, height: isTall && !state.remote ? 260 : 150,
                                  scanning: isRecognizing, onZoom: onZoom)
                card
                if isRecognizing {
                    Text("可以先返回，识别完会出现在账本里")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("receipt-recognizing")
                }
            }
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.s)
            .animation(reduceMotion ? nil : .smooth, value: state.phase.key)
        }
        .background(Color.pageBackground)
        .safeAreaBar(edge: .bottom) { footer }
    }

    @ViewBuilder
    private var card: some View {
        switch state.phase {
        case .loading:
            EmptyView()
        case .recognizing:
            ReceiptSkeletonCard()
        case .expense(.success(let preview)):
            ReceiptExpenseCard(preview: preview, planRow: state.planRow, placeRow: state.placeRow, onSelectPlan: onSelectPlan, onSelectPlace: onSelectPlace)
        case .expense(.failure(let error)), .booking(.failure(let error), _):
            ReceiptNoticeCard(title: error.localizedDescription)
        case .booking(.success(let proposal), let payment):
            ReceiptBookingCard(proposal: proposal, payment: payment, myName: state.myName)
        case .recorded(let preview):
            ReceiptExpenseCard(preview: preview, handled: "已入账", planRow: state.planRow, placeRow: state.placeRow)
        case .planned(let plan):
            ReceiptPlanCard(plan: plan)
        case .failed(let detail):
            ReceiptNoticeCard(title: "没认出来", detail: detail,
                              secondary: state.canRecognize ? ReceiptNoticeCard.Action("重新识别", "receipt-retry", onRetry) : nil,
                              primary: state.canAct ? ReceiptNoticeCard.Action("自己填", "receipt-manual", onManual) : nil)
        case .idle(let detail):
            ReceiptNoticeCard(title: "待识别", detail: detail,
                              secondary: state.canRecognize ? ReceiptNoticeCard.Action("重新识别", "receipt-retry", onRetry) : nil,
                              primary: state.canAct ? ReceiptNoticeCard.Action("自己填", "receipt-manual", onManual) : nil)
        case .signedOut:
            ReceiptNoticeCard(title: "小票已保存，登录后马上识别",
                              secondary: state.canRecognize ? ReceiptNoticeCard.Action("登录", "receipt-sign-in", onSignIn) : nil,
                              primary: state.canAct ? ReceiptNoticeCard.Action("自己填", "receipt-manual", onManual) : nil)
        case .notice(let text):
            ReceiptNoticeCard(title: text)
        }
    }

    @ViewBuilder
    private var footer: some View {
        switch state.phase {
        case .expense(.success), .booking(.success, _):
            if state.canAct { confirmBar(editable: isExpense) }
        case .expense(.failure), .booking(.failure, _):
            if state.canAct { textButton("让 AI 改一下", "receipt-revise", onRevise).padding(.bottom, Spacing.s) }
        case .recorded:
            ReceiptPrimaryButton(title: "查看这笔", id: "receipt-open-expense", action: onOpenExpense).padding(Spacing.l)
        case .planned:
            ReceiptPrimaryButton(title: "打开行程", id: "receipt-open-plan", action: onOpenPlan).padding(Spacing.l)
        default:
            EmptyView()
        }
    }

    private func confirmBar(editable: Bool) -> some View {
        VStack(spacing: Spacing.s) {
            ReceiptPrimaryButton(title: "记下", id: "receipt-accept", busy: state.busy, action: onAccept)
            HStack(spacing: Spacing.xl) {
                if editable { textButton("在表单里改", "receipt-edit", onEdit) }
                textButton("让 AI 改一下", "receipt-revise", onRevise)
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.s)
        .disabled(state.busy)
    }

    private func textButton(_ title: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(minHeight: 44)
            .accessibilityIdentifier(id)
    }
}

struct ReceiptPrimaryButton: View {
    var title: String
    var id: String
    var busy = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Text(title).opacity(busy ? 0 : 1)
                if busy { ProgressView().tint(.white) }
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Color.accentColor, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }
}
