import LedgerDomain
import LedgerPersistence
import UIKit

// One unrecorded stay: the likeliest place (a menu swaps it), when and how long, the amount to type and whether to record it.
final class ExpenseBackfillRowView: UIView, UITextFieldDelegate {
    var onToggle: ((Int) -> Void)?
    var onAmount: ((Int, String) -> Void)?
    var onPlace: ((Int, Int?) -> Void)?
    private let tile = IconTileView()
    private let title = UILabel()
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.down"))
    // Laid over the name: tapping it opens the nearby places to pick from.
    private let placeMenu: UIButton = {
        let button = UIButton(type: .system)
        button.showsMenuAsPrimaryAction = true
        return button
    }()
    private let detail = UILabel()
    private let field = UITextField()
    private let status = UILabel()
    private let check: UIButton = {
        var configuration = UIButton.Configuration.plain()
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .title3, scale: .medium)
        configuration.contentInsets = .zero
        return UIButton(configuration: configuration)
    }()
    private var index = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        detail.font = .appPreferredFont(forTextStyle: .footnote)
        detail.textColor = .secondaryLabel
        detail.numberOfLines = 0
        field.font = ExpenseChangeGroup.amountFont
        field.textAlignment = .right
        field.keyboardType = .decimalPad
        field.placeholder = String(localized: "Amount")
        field.backgroundColor = .tertiarySystemFill
        field.layer.cornerRadius = 10
        field.layer.cornerCurve = .continuous
        field.rightView = UIView(frame: CGRect(x: 0, y: 0, width: Spacing.s, height: 1))
        field.rightViewMode = .always
        field.delegate = self
        field.addAction(UIAction { [weak self] _ in self?.typed() }, for: .editingChanged)
        status.font = .appPreferredFont(forTextStyle: .subheadline)
        status.setContentCompressionResistancePriority(.required, for: .horizontal)
        check.addAction(UIAction { [weak self] _ in self.map { $0.onToggle?($0.index) } }, for: .primaryActionTriggered)
        title.font = .preferredFont(.body, weight: .medium)
        title.numberOfLines = 2
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .caption1, scale: .small)
        chevron.tintColor = .secondaryLabel
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        let name = UIStackView(arrangedSubviews: [title, chevron])
        name.spacing = Spacing.xs
        name.alignment = .center
        placeMenu.translatesAutoresizingMaskIntoConstraints = false
        name.addSubview(placeMenu)
        NSLayoutConstraint.activate([
            placeMenu.topAnchor.constraint(equalTo: name.topAnchor), placeMenu.bottomAnchor.constraint(equalTo: name.bottomAnchor),
            placeMenu.leadingAnchor.constraint(equalTo: name.leadingAnchor), placeMenu.trailingAnchor.constraint(equalTo: name.trailingAnchor),
        ])
        let text = UIStackView(arrangedSubviews: [name, detail])
        text.axis = .vertical
        text.spacing = 2
        text.alignment = .leading
        let row = UIStackView(arrangedSubviews: [tile, text, field, status, check])
        row.alignment = .center
        row.spacing = Spacing.m
        row.translatesAutoresizingMaskIntoConstraints = false
        field.translatesAutoresizingMaskIntoConstraints = false
        check.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            field.widthAnchor.constraint(equalToConstant: 84), field.heightAnchor.constraint(equalToConstant: 36),
            check.widthAnchor.constraint(equalToConstant: 32), check.heightAnchor.constraint(equalToConstant: 44),
            row.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.xs),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.xs),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    struct State {
        var stay: ExpenseBackfillProposal.Stay
        var index: Int
        var place: Int?
        var amount: String
        var currency: String
        var selected: Bool
        var editable: Bool
        // Once answered: what this row became, shown instead of the field.
        var result: (text: String, done: Bool)?
    }

    func show(_ state: State) {
        index = state.index
        let place = state.place.flatMap { state.stay.places.indices.contains($0) ? state.stay.places[$0] : nil }
        tile.show(symbol: CategoryStyle.symbol(for: place?.category, merchant: place?.name ?? ""), color: CategoryStyle.color(for: place?.category))
        title.text = place?.name ?? state.stay.area ?? String(localized: "Unknown place")
        let canSwap = state.editable && !state.stay.places.isEmpty
        chevron.isHidden = !canSwap
        placeMenu.menu = canSwap ? menu(state) : nil
        placeMenu.isHidden = !canSwap
        placeMenu.accessibilityLabel = String(localized: "Change the place")
        detail.text = Self.when(state.stay)
        if let result = state.result {
            field.isHidden = true
            check.isHidden = true
            status.isHidden = false
            status.text = result.text
            status.textColor = result.done ? .matcha : .secondaryLabel
        } else {
            field.isHidden = false
            status.isHidden = true
            check.isHidden = !state.editable
            field.isEnabled = state.editable
            if !field.isFirstResponder { field.text = AmountInput.display(state.amount) }
            field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: Spacing.s, height: 1))
            field.leftViewMode = .always
            field.accessibilityLabel = String(localized: "Amount at \(place?.name ?? state.stay.area ?? "")")
            check.configuration?.image = UIImage(systemName: state.selected ? "checkmark.circle.fill" : "circle")
            check.configuration?.baseForegroundColor = state.selected ? .tintColor : .secondaryLabel
            check.accessibilityLabel = state.selected ? String(localized: "Skip this stay") : String(localized: "Record this stay")
        }
        alpha = state.result == nil && !state.selected ? 0.6 : 1
    }

    static func when(_ stay: ExpenseBackfillProposal.Stay) -> String {
        let interval = stay.interval
        let minutes = Int((interval.duration / 60).rounded())
        let length = Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
        let times = interval.start.formatted(date: .omitted, time: .shortened) + "–" + interval.end.formatted(date: .omitted, time: .shortened)
        return [times, String(localized: "Stayed \(length)"), stay.area].compactMap { $0 }.joined(separator: " · ")
    }

    private func menu(_ state: State) -> UIMenu {
        let places = state.stay.places.enumerated().map { offset, place in
            UIAction(title: place.name, subtitle: place.distanceM.map { String(localized: "\(Int($0)) m away") },
                     state: state.place == offset ? .on : .off) { [weak self] _ in self?.onPlace?(state.index, offset) }
        }
        let none = UIAction(title: String(localized: "None of these"), state: state.place == nil ? .on : .off) { [weak self] _ in self?.onPlace?(state.index, nil) }
        return UIMenu(children: [UIMenu(options: .displayInline, children: places), none])
    }

    private func typed() {
        let raw = AmountInput.raw(field.text ?? "")
        field.text = AmountInput.display(raw)
        onAmount?(index, raw)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }
}
