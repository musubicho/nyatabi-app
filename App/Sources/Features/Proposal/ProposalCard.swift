import LedgerDomain
import LedgerPersistence
import UIKit

struct ProposalCardConfiguration: UIContentConfiguration {
    var id: EntityID
    var readOnly = false
    var footnote: String?
    var state: ProposalState
    var preview: Result<ProposalPreview, Error>
    var placeRow: ProposalPlaceRow?
    var placeTitle: String?
    var planRow: ProposalPlanRow?
    var target: Ledger?
    var targetOptions: [Ledger] = []
    var showsTarget = false
    var accepting = false
    var onAccept: @MainActor () -> Void
    var onDismiss: @MainActor () -> Void
    var onOpen: @MainActor () -> Void
    var onSelectPlace: @MainActor (Candidate?) -> Void
    var onSelectPlan: @MainActor (Plan?) -> Void
    var onRetarget: @MainActor (Ledger) -> Void

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { ProposalCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> ProposalCardConfiguration { self }
}

final class ProposalCardContentView: ChatCardContentView<ProposalCardConfiguration> {
    private let body = UIStackView()
    private let header = CardHeaderView()
    private let details = ProposalDetailsView()
    private let accepted = ProposalAcceptedRowView()
    private let press = PressControl()
    private let warningSlot = UIStackView()
    private let footerSlot = UIStackView()
    private let chip = TargetChipButton()
    private let spinner = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    private var baseTop: NSLayoutConstraint?
    private lazy var belowChip = card.topAnchor.constraint(equalTo: chip.bottomAnchor, constant: Spacing.s + Spacing.xs)
    private var footerKey: String?
    private var warningText: String?

    override init(configuration: ProposalCardConfiguration) {
        super.init(configuration: configuration)
        baseTop = constraints.first { $0.firstItem === card && $0.firstAttribute == .top }
        card.inset = 0
        card.stack.spacing = 0
        body.axis = .vertical
        body.spacing = Spacing.m
        body.isLayoutMarginsRelativeArrangement = true
        warningSlot.axis = .vertical
        footerSlot.axis = .vertical
        card.stack.addArrangedSubview(body)
        header.show(String(localized: "Expense"), symbol: "receipt")
        for view in [header, details, accepted, warningSlot, footerSlot] { body.addArrangedSubview(view) }

        press.dimmed = body
        press.isAccessibilityElement = true
        press.accessibilityTraits = .button
        press.addAction(UIAction { [weak self] _ in self?.current.onOpen() }, for: .touchUpInside)
        let spinnerView = UIActivityIndicatorView(style: .medium)
        spinnerView.startAnimating()
        spinner.contentView.addSubview(spinnerView)
        spinner.layer.cornerRadius = 22
        spinner.clipsToBounds = true
        spinner.isAccessibilityElement = true
        spinner.accessibilityLabel = String(localized: "Preparing the expense…")
        for view in [press, chip, spinner, spinnerView] as [UIView] { view.translatesAutoresizingMaskIntoConstraints = false }
        card.addSubview(press)
        addSubview(chip)
        addSubview(spinner)
        NSLayoutConstraint.activate([
            press.topAnchor.constraint(equalTo: card.topAnchor),
            press.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            press.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            press.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            chip.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            chip.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            chip.trailingAnchor.constraint(lessThanOrEqualTo: layoutMarginsGuide.trailingAnchor),
            chip.heightAnchor.constraint(equalToConstant: 32),
            spinner.widthAnchor.constraint(equalToConstant: 44),
            spinner.heightAnchor.constraint(equalToConstant: 44),
            spinner.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
            spinnerView.centerXAnchor.constraint(equalTo: spinner.contentView.centerXAnchor),
            spinnerView.centerYAnchor.constraint(equalTo: spinner.contentView.centerYAnchor),
        ])
        apply()
    }

    override func apply() {
        setDrafting(current.state == .drafting)
        setNeedsUpdateProperties()
        updatePropertiesIfNeeded()
    }

    override func updateProperties() {
        super.updateProperties()
        card.alpha = current.state == .dismissed ? 0.55 : 1
        card.isUserInteractionEnabled = !current.accepting
        spinner.isHidden = !current.accepting
        updateChip()
        // The recorded card collapses to one row; every other state leads with what kind of card it is.
        header.isHidden = current.state == .accepted && (try? current.preview.get()) != nil
        if current.state == .accepted, case .success(let preview) = current.preview {
            body.directionalLayoutMargins = NSDirectionalEdgeInsets(top: Spacing.m, leading: Spacing.l, bottom: Spacing.m, trailing: Spacing.l)
            accepted.show(preview, planRow: current.planRow)
            press.accessibilityLabel = accepted.accessibilityLabel
            if current.footnote == nil { show(accepted) } else { show(accepted, footerSlot) }
            press.isHidden = false
            renderFooter()
            return
        }
        body.directionalLayoutMargins = NSDirectionalEdgeInsets(top: Spacing.l, leading: Spacing.l, bottom: Spacing.l, trailing: Spacing.l)
        press.isHidden = true
        switch current.preview {
        case .success(let preview):
            details.show(preview, placeRow: current.placeRow, placeTitle: current.placeTitle, planRow: current.planRow, streams: current.state == .drafting,
                         onSelectPlace: { [weak self] in self?.current.onSelectPlace($0) },
                         onSelectPlan: { [weak self] in self?.current.onSelectPlan($0) })
            show(details, footerSlot)
        case .failure(let error):
            if warningText != NetworkFailure.message(error) {
                warningText = NetworkFailure.message(error)
                warningSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
                warningSlot.addArrangedSubview(ChatCardParts.warning(NetworkFailure.message(error)))
            }
            show(warningSlot, footerSlot)
        }
        renderFooter()
    }

    private func show(_ visible: UIView...) {
        for view in [details, accepted, warningSlot, footerSlot] as [UIView] where view.isHidden == visible.contains(view) {
            view.isHidden = !visible.contains(view)
        }
    }

    private func updateChip() {
        let shows = current.showsTarget
        chip.isHidden = !shows
        if shows {
            chip.show(current.target, options: current.targetOptions) { [weak self] in self?.current.onRetarget($0) }
            chip.isEnabled = !current.accepting
        }
        guard belowChip.isActive != shows else { return }
        baseTop?.isActive = false
        belowChip.isActive = false
        (shows ? belowChip : baseTop)?.isActive = true
    }

    private func renderFooter() {
        let success = (try? current.preview.get()) != nil
        let key = "\(current.readOnly)-\(current.state)-\(success)-\(current.accepting)-\(current.footnote ?? "")"
        guard key != footerKey else { return }
        footerKey = key
        footerSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let footer: UIView = switch current.state {
        case .pending where current.readOnly, .drafting where current.readOnly:
            ChatCardParts.note(current.footnote ?? String(localized: "Read-only"))
        case .pending, .drafting:
            ChatCardParts.trailing([
                ChatCardParts.button(String(localized: "Not Now"), identifier: "proposal-dismiss") { [weak self] in self?.current.onDismiss() },
            ] + (success ? [ChatCardParts.button(String(localized: "Record"), prominent: true, identifier: "proposal-accept") { [weak self] in self?.current.onAccept() }] : []))
        case .accepted:
            current.footnote.map { ChatCardParts.note($0) as UIView } ?? recordedButton()
        case .dismissed:
            ChatCardParts.note(current.footnote ?? String(localized: "Dismissed"))
        }
        if current.state == .drafting { ChatCardParts.reserve(footer) }
        footerSlot.addArrangedSubview(footer)
        for case let button as UIButton in footer.subviews { button.isEnabled = !current.accepting }
    }

    private func recordedButton() -> UIView {
        let button = ChatCardParts.button(String(localized: "Recorded")) { [weak self] in self?.current.onOpen() }
        button.configuration?.image = UIImage(systemName: "checkmark.circle.fill")
        button.configuration?.imagePadding = 6
        button.configuration?.baseForegroundColor = .matcha
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return UIStackView(arrangedSubviews: [button, spacer])
    }
}

private final class PressControl: UIControl {
    weak var dimmed: UIView?

    override var isHighlighted: Bool {
        didSet { dimmed?.alpha = isHighlighted ? 0.6 : 1 }
    }
}

private final class TargetChipButton: UIButton {
    private let content = UIStackView()
    private let name = UILabel()

    init() {
        super.init(frame: .zero)
        var configuration = UIButton.Configuration.plain()
        configuration.background.backgroundColor = UIColor.tintColor.withAlphaComponent(0.1)
        configuration.cornerStyle = .capsule
        self.configuration = configuration
        showsMenuAsPrimaryAction = true
        let font = UIFont.preferredFont(.footnote, weight: .semibold)
        let prefix = UILabel()
        prefix.text = String(localized: "Record to")
        prefix.textColor = .secondaryLabel
        name.textColor = .tintColor
        for label in [prefix, name] { label.font = font }
        prefix.setContentCompressionResistancePriority(.required, for: .horizontal)
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let chevron = UIImageView(image: UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(font: .preferredFont(.caption2, weight: .bold))))
        chevron.tintColor = .tintColor
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        for view in [prefix, name, chevron] { content.addArrangedSubview(view) }
        content.spacing = Spacing.xs
        content.alignment = .center
        content.isUserInteractionEnabled = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.m),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.m),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isHighlighted: Bool {
        didSet { content.alpha = isHighlighted ? 0.5 : 1 }
    }

    // The labels size the chip. The button's own size (it has no title) would win against the name and squeeze it to nothing.
    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric) }

    func show(_ current: Ledger?, options: [Ledger], onSelect: @escaping @MainActor (Ledger) -> Void) {
        name.text = current?.name ?? String(localized: "Choose a trip or ledger")
        accessibilityLabel = String(localized: "Record to \(current?.name ?? String(localized: "not selected"))")
        menu = UIMenu(children: options.map { ledger in
            UIAction(title: ledger.name, image: ledger.id == current?.id ? UIImage(systemName: "checkmark") : nil) { _ in onSelect(ledger) }
        })
    }
}
