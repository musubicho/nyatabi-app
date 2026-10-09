import LedgerDomain
import LedgerPersistence
import UIKit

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
    var reconnecting = false
}

final class ReceiptResultView: UIView {
    var state = ReceiptResultState() {
        didSet { render(animated: oldValue.phase.key != state.phase.key && window != nil) }
    }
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

    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let paper = ReceiptPaperView()
    private let skeleton = ReceiptSkeletonView()
    private let expense = ReceiptExpenseCardView()
    private let booking = ReceiptBookingCardView()
    private let planned = ReceiptPlanCardView()
    private let notice = ReceiptNoticeCardView()
    private let hint = UILabel()
    private let footer = UIView()
    private let primary = UIButton(configuration: .prominentGlass())
    private var primaryAction: () -> Void = {}

    private var cards: [UIView] { [skeleton, expense, booking, planned, notice] }

    var zoomSource: UIView? {
        if !paper.isHidden { return paper.zoomSource }
        return expense.isHidden || expense.thumbnail.isHidden ? nil : expense.thumbnail
    }

    init() {
        super.init(frame: .zero)
        backgroundColor = .pageBackground
        scrollView.alwaysBounceVertical = true
        scrollView.bottomEdgeEffect.style = .soft
        stack.axis = .vertical
        stack.spacing = Spacing.l
        hint.text = String(localized: "You can go back; the result appears once it's read")
        hint.font = .preferredFont(forTextStyle: .footnote)
        hint.textColor = .secondaryLabel
        hint.textAlignment = .center
        hint.numberOfLines = 0
        hint.accessibilityIdentifier = "receipt-recognizing"
        paper.onZoom = { [weak self] in self?.onZoom() }
        for view in [paper] + cards + [hint] { stack.addArrangedSubview(view) }
        stack.setCustomSpacing(Spacing.xl, after: paper)
        var configuration = primary.configuration
        configuration?.buttonSize = .large
        configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
            var attributes = $0
            attributes.font = .preferredFont(.body, weight: .semibold)
            return attributes
        }
        primary.configuration = configuration
        primary.addAction(UIAction { [weak self] _ in self?.primaryAction() }, for: .primaryActionTriggered)
        let edge = UIScrollEdgeElementContainerInteraction()
        edge.scrollView = scrollView
        edge.edge = .bottom
        footer.addInteraction(edge)
        for view in [scrollView, stack, footer, primary] as [UIView] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(scrollView)
        scrollView.addSubview(stack)
        addSubview(footer)
        footer.addSubview(primary)
        let content = scrollView.contentLayoutGuide
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: Spacing.m),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -Spacing.l),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Spacing.l),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -Spacing.l),
            stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -Spacing.l * 2),
            footer.leadingAnchor.constraint(equalTo: leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: bottomAnchor),
            primary.topAnchor.constraint(equalTo: footer.topAnchor, constant: Spacing.s),
            primary.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: Spacing.l),
            primary.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -Spacing.l),
            primary.bottomAnchor.constraint(equalTo: footer.safeAreaLayoutGuide.bottomAnchor, constant: -Spacing.s),
        ])
        render(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.contentInset.bottom = footer.isHidden ? 0 : max(0, footer.bounds.height - safeAreaInsets.bottom)
    }

    private var isRecognizing: Bool {
        if case .recognizing = state.phase { true } else { false }
    }

    private var showsPaper: Bool {
        switch state.phase {
        case .loading, .expense(.success), .recorded: false
        default: true
        }
    }

    private var paperHeight: CGFloat {
        switch state.phase {
        case .recognizing, .failed, .idle, .signedOut: 320
        default: 200
        }
    }

    private func render(animated: Bool) {
        let flightStart = animated && !paper.isHidden && state.image != nil ? paper.convert(paper.paperFrame, to: self) : nil
        let outgoing = animated ? snapshotContent(hidingPaper: flightStart != nil) : nil
        let footerWasHidden = footer.isHidden
        paper.show(image: state.image, remote: state.remote, height: paperHeight, scanning: isRecognizing)
        let shown = configureCard()
        configureFooter()
        UIView.performWithoutAnimation {
            paper.isHidden = !showsPaper
            for card in cards { card.isHidden = card !== shown }
            hint.isHidden = !isRecognizing
            layoutIfNeeded()
        }
        guard animated else { return }
        stack.alpha = 0
        stack.transform = CGAffineTransform(translationX: 0, y: Spacing.m)
        if footerWasHidden && !footer.isHidden { footer.alpha = 0 }
        UIView.animate(springDuration: 0.4, bounce: 0) {
            outgoing?.alpha = 0
            stack.alpha = 1
            stack.transform = .identity
            footer.alpha = 1
        } completion: { _ in
            outgoing?.removeFromSuperview()
        }
        guard let flightStart, let image = state.image, shown === expense, !expense.thumbnail.isHidden else { return }
        fly(image, from: flightStart, to: expense.thumbnail.convert(expense.thumbnail.bounds, to: self))
    }

    private func snapshotContent(hidingPaper: Bool) -> UIView? {
        if hidingPaper { paper.alpha = 0 }
        defer { paper.alpha = 1 }
        guard let snapshot = stack.snapshotView(afterScreenUpdates: hidingPaper) else { return nil }
        snapshot.frame = stack.convert(stack.bounds, to: self)
        insertSubview(snapshot, belowSubview: footer)
        return snapshot
    }

    private func fly(_ image: UIImage, from start: CGRect, to end: CGRect) {
        let flight = UIImageView(image: image)
        flight.contentMode = .scaleAspectFill
        flight.clipsToBounds = true
        flight.layer.cornerRadius = 6
        flight.layer.cornerCurve = .continuous
        flight.frame = start
        addSubview(flight)
        expense.thumbnail.alpha = 0
        UIView.animate(springDuration: 0.45, bounce: 0) {
            flight.frame = end
        } completion: { [weak self] _ in
            flight.removeFromSuperview()
            self?.expense.thumbnail.alpha = 1
        }
    }

    private func configureCard() -> UIView? {
        let canAct = state.canAct
        let revise = canAct ? ReceiptNoticeCardView.Action(String(localized: "Ask Musubi to Change It"), "receipt-revise") { [weak self] in self?.onRevise() } : nil
        let manual = canAct ? ReceiptNoticeCardView.Action(String(localized: "Fill It In Myself"), "receipt-manual") { [weak self] in self?.onManual() } : nil
        let retry = state.canRecognize ? ReceiptNoticeCardView.Action(String(localized: "Read Again"), "receipt-retry") { [weak self] in self?.onRetry() } : nil
        expense.isUserInteractionEnabled = !state.busy
        booking.isUserInteractionEnabled = !state.busy
        switch state.phase {
        case .loading:
            return nil
        case .recognizing:
            skeleton.show(reconnecting: state.reconnecting)
            return skeleton
        case .expense(.success(let preview)):
            expense.show(preview, planRow: state.planRow, placeRow: state.placeRow, image: state.image,
                         onSelectPlan: { [weak self] in self?.onSelectPlan($0) }, onSelectPlace: { [weak self] in self?.onSelectPlace($0) },
                         onZoom: { [weak self] in self?.onZoom() },
                         onEdit: canAct ? { [weak self] in self?.onEdit() } : nil, onRevise: canAct ? { [weak self] in self?.onRevise() } : nil)
            return expense
        case .recorded(let preview):
            expense.show(preview, handled: String(localized: "Recorded"), planRow: state.planRow, placeRow: state.placeRow, image: state.image,
                         onSelectPlan: { _ in }, onSelectPlace: { _ in }, onZoom: { [weak self] in self?.onZoom() }, onEdit: nil, onRevise: nil)
            return expense
        case .expense(.failure(let error)), .booking(.failure(let error), _):
            notice.show(title: NetworkFailure.message(error), primary: revise)
            return notice
        case .booking(.success(let proposal), let payment):
            booking.show(proposal, payment: payment, myName: state.myName, onRevise: canAct ? { [weak self] in self?.onRevise() } : nil)
            return booking
        case .planned(let plan):
            planned.show(plan)
            return planned
        case .failed(let detail):
            notice.show(title: String(localized: "Couldn't read it"), detail: detail, secondary: retry, primary: manual)
            return notice
        case .idle(let detail):
            notice.show(title: String(localized: "Waiting to be read"), detail: detail, secondary: retry, primary: manual)
            return notice
        case .signedOut:
            let signIn = state.canRecognize ? ReceiptNoticeCardView.Action(String(localized: "Sign In"), "receipt-sign-in") { [weak self] in self?.onSignIn() } : nil
            notice.show(title: String(localized: "Receipt saved; it's read as soon as you sign in"), secondary: signIn, primary: manual)
            return notice
        case .notice(let text):
            notice.show(title: text)
            return notice
        }
    }

    private func configureFooter() {
        switch state.phase {
        case .expense(.success(let preview)) where state.canAct:
            showPrimary(String(localized: "Record \(preview.total.formatted)"), "receipt-accept", busy: state.busy) { [weak self] in self?.onAccept() }
        case .booking(.success, _) where state.canAct:
            showPrimary(String(localized: "Record"), "receipt-accept", busy: state.busy) { [weak self] in self?.onAccept() }
        case .recorded:
            showPrimary(String(localized: "View Expense"), "receipt-open-expense") { [weak self] in self?.onOpenExpense() }
        case .planned:
            showPrimary(String(localized: "Open Plans"), "receipt-open-plan") { [weak self] in self?.onOpenPlan() }
        default:
            footer.isHidden = true
        }
        setNeedsLayout()
    }

    private func showPrimary(_ title: String, _ id: String, busy: Bool = false, _ action: @escaping () -> Void) {
        footer.isHidden = false
        primaryAction = action
        primary.configuration?.title = title
        primary.configuration?.showsActivityIndicator = busy
        primary.isEnabled = !busy
        primary.accessibilityLabel = title
        primary.accessibilityIdentifier = id
    }
}
