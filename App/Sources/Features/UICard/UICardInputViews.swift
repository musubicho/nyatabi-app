import AgentClient
import LedgerDomain
import UIKit

// How a bound setting is changed in a card: a switch, a segmented control (up to three values), a menu, text, or a date range.
@MainActor
enum UICardSettingControl: Equatable {
    case toggle
    case choice([String])
    case text
    case dates

    // The true/false settings: the global ones, and the ledger's location sharing.
    static let toggles = SettingsWriter.bools.union(["ledger.shareLocation"])

    static func control(for id: String) -> UICardSettingControl {
        if toggles.contains(id) { return .toggle }
        let precisions = TrackPrecision.allCases.map(\.rawValue)
        return switch id {
        case "footprint.tripDefault": .choice(precisions)
        case "footprint.everyday": .choice(["off"] + precisions)
        case "ledger.trackDetail": .choice(["follow"] + precisions)
        case "footprint.simplifyAfter": .choice(TrackHistory.allCases.map(\.rawValue))
        case "tripView.default": .choice(["automatic"] + TripView.allCases.map(\.rawValue))
        case "liveActivity.reminderMinutes": .choice(TripActivitySettings.reminderChoices.map(String.init))
        case "lobehub.model": .choice(LobeHubAccount.shared.models.map(\.id))
        case "ledger.cover": .choice(LedgerCovers.all)
        case "ledger.dates": .dates
        default: .text
        }
    }

    static func needsProBadge(_ id: String) -> Bool {
        (SettingsWriter.proToTurnOn.contains(id) || SettingsWriter.proValues[id] != nil) && !BillingModel.shared.isPro
    }
}

// A labelled row with a control at its trailing edge (or under it, for text): the shared frame of settings and inputs.
class UICardControlRow: UIStackView {
    let label = UILabel()
    let note = UILabel()
    let line = UIStackView()

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = Spacing.xs
        isLayoutMarginsRelativeArrangement = true
        directionalLayoutMargins = NSDirectionalEdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)
        label.font = .appPreferredFont(forTextStyle: .body)
        label.numberOfLines = 0
        note.font = .appPreferredFont(forTextStyle: .footnote)
        note.textColor = .secondaryLabel
        note.numberOfLines = 0
        let labels = UIStackView(arrangedSubviews: [label, note])
        labels.axis = .vertical
        labels.spacing = 2
        line.alignment = .center
        line.spacing = Spacing.m
        line.addArrangedSubview(labels)
        addArrangedSubview(line)
        heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func setLabel(_ text: String, note: String?, pro: Bool = false) {
        let title = NSMutableAttributedString(string: text, attributes: [.font: label.font as Any, .foregroundColor: UIColor.label])
        if pro {
            title.append(NSAttributedString(string: "  " + Brand.pro, attributes: [.font: UIFont.preferredFont(.caption2, weight: .semibold), .foregroundColor: UIColor.kin]))
        }
        label.attributedText = title
        self.note.text = note
        self.note.isHidden = note == nil
    }

    // The control goes beside the label, or under it when it needs the width (text).
    func place(_ control: UIView, below: Bool = false) {
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        below ? addArrangedSubview(control) : line.addArrangedSubview(control)
    }
}

// A bound setting: the user's change is written at once (UICardActions.setting); the control then shows what was written.
final class UICardSettingView: UICardControlRow, UICardNodeView, UITextFieldDelegate {
    private var id = ""
    private var control: UICardSettingControl?
    private var actions = UICardActions()
    private let toggle = UICardText.toggle()
    private var segments: UISegmentedControl?
    private let menu = UIButton(configuration: .plain())
    private let field = UITextField()
    private let start = UIDatePicker(), end = UIDatePicker()

    func update(_ node: CardSession.Node, _ renderer: UICardRenderer) {
        id = node.props["id"]?.string ?? ""
        actions = renderer.context.actions
        setLabel(UICardText.string(node.props["label"]) ?? SettingsLabels.title(id), note: UICardText.string(node.props["note"]), pro: UICardSettingControl.needsProBadge(id))
        let kind = UICardSettingControl.control(for: id)
        if control != kind { build(kind) }
        show(renderer.context.settings[id])
        for control in [toggle, segments, menu, field, start, end] as [UIView?] { control?.accessibilityLabel = SettingsLabels.title(id) }
    }

    private func build(_ kind: UICardSettingControl) {
        control = kind
        switch kind {
        case .toggle:
            toggle.addAction(UIAction { [weak self] _ in self.map { $0.actions.setting($0.id, $0.toggle.isOn ? "true" : "false") } }, for: .valueChanged)
            place(toggle)
        case .choice(let values) where values.count <= 3:
            let control = UISegmentedControl(items: values.map { SettingsLabels.value(id, $0) })
            control.addAction(UIAction { [weak self, weak control] _ in
                guard let self, let control, values.indices.contains(control.selectedSegmentIndex) else { return }
                actions.setting(id, values[control.selectedSegmentIndex])
            }, for: .valueChanged)
            segments = control
            place(control, below: true)
        case .choice:
            menu.showsMenuAsPrimaryAction = true
            menu.configuration?.image = UIImage(systemName: "chevron.up.chevron.down", withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1))
            menu.configuration?.imagePlacement = .trailing
            menu.configuration?.imagePadding = Spacing.xs
            menu.configuration?.baseForegroundColor = .secondaryLabel
            place(menu)
        case .text:
            field.textAlignment = .right
            field.font = .appPreferredFont(forTextStyle: .body)
            field.textColor = .secondaryLabel
            field.returnKeyType = .done
            field.delegate = self
            field.widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
            place(field)
        case .dates:
            for picker in [start, end] {
                picker.datePickerMode = .date
                picker.preferredDatePickerStyle = .compact
                picker.addAction(UIAction { [weak self] _ in self?.commitDates() }, for: .valueChanged)
            }
            let pair = UIStackView(arrangedSubviews: [start, end])
            pair.spacing = Spacing.xs
            place(pair)
        }
    }

    private func show(_ raw: String?) {
        switch control {
        case .toggle: toggle.setOn(raw == "true", animated: window != nil)
        case .choice(let values) where values.count <= 3: segments?.selectedSegmentIndex = raw.flatMap(values.firstIndex(of:)) ?? UISegmentedControl.noSegment
        case .choice(let values):
            menu.configuration?.title = SettingsLabels.value(id, raw)
            menu.menu = UIMenu(children: values.map { value in
                UIAction(title: SettingsLabels.value(id, value), state: value == raw ? .on : .off) { [weak self] _ in self.map { $0.actions.setting($0.id, value) } }
            })
        case .text: if !field.isFirstResponder { field.text = raw }
        case .dates:
            let days = raw?.components(separatedBy: "..") ?? []
            if days.count == 2, let from = DayFormat.date(days[0]), let to = DayFormat.date(days[1]) {
                start.date = from
                end.date = to
            }
        case nil: break
        }
    }

    private func commitDates() {
        let format = Date.ISO8601FormatStyle(timeZone: .current).year().month().day().dateSeparator(.dash)
        actions.setting(id, "\(start.date.formatted(format))..\(end.date.formatted(format))")
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        let text = textField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !text.isEmpty { actions.setting(id, text) }
    }
}

// The card's own inputs. Each change goes to the card's logic as a change event; a named one is also what Submit sends.
final class UICardInputView: UICardControlRow, UICardNodeView {
    private var node = ""
    private var type = ""
    private var actions = UICardActions()
    private var options: [AgentValue] = []
    private let toggle = UICardText.toggle()
    private var segments: UISegmentedControl?
    private let menu = UIButton(configuration: .plain())
    private let stepper = UIStepper()
    private let count = UILabel()
    private let field = UITextField()
    private let day = UIDatePicker()

    func update(_ node: CardSession.Node, _ renderer: UICardRenderer) {
        self.node = node.id
        actions = renderer.context.actions
        setLabel(UICardText.string(node.props["label"]) ?? "", note: UICardText.string(node.props["note"]))
        label.isHidden = label.attributedText?.length == 0
        if type != node.type { build(node) }
        show(node)
        let title = UICardText.string(node.props["label"]) ?? UICardText.string(node.props["name"])
        for control in [toggle, segments, menu, stepper, field, day] as [UIView?] { control?.accessibilityLabel = title }
    }

    private func send(_ value: AgentValue) { actions.event(node, .change, value) }

    private func build(_ node: CardSession.Node) {
        type = node.type
        switch node.type {
        case "Toggle":
            toggle.addAction(UIAction { [weak self] _ in self.map { $0.send(.bool($0.toggle.isOn)) } }, for: .valueChanged)
            place(toggle)
        case "Picker":
            guard case .array(let items) = node.props["options"] else { return }
            options = items
            let labels = items.map { UICardText.string($0["label"]) ?? "" }
            if node.props["style"]?.string == "segmented" || (node.props["style"] == nil && items.count <= 3) {
                let control = UISegmentedControl(items: labels)
                control.addAction(UIAction { [weak self, weak control] _ in
                    guard let self, let control, options.indices.contains(control.selectedSegmentIndex) else { return }
                    send(options[control.selectedSegmentIndex]["value"] ?? .null)
                }, for: .valueChanged)
                segments = control
                place(control, below: items.count > 3)
            } else {
                menu.showsMenuAsPrimaryAction = true
                menu.configuration?.image = UIImage(systemName: "chevron.up.chevron.down", withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1))
                menu.configuration?.imagePlacement = .trailing
                menu.configuration?.imagePadding = Spacing.xs
                menu.configuration?.baseForegroundColor = .secondaryLabel
                place(menu)
            }
        case "Stepper":
            count.font = UICardText.number(.body, weight: .medium)
            stepper.addAction(UIAction { [weak self] _ in self.map { $0.send(.number(Decimal($0.stepper.value))) } }, for: .valueChanged)
            let pair = UIStackView(arrangedSubviews: [count, stepper])
            pair.spacing = Spacing.m
            pair.alignment = .center
            place(pair)
        case "TextField":
            field.font = .appPreferredFont(forTextStyle: .body)
            field.borderStyle = .none
            field.backgroundColor = UIColor.iconInk.withAlphaComponent(0.06)
            field.layer.cornerRadius = 10
            field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
            field.leftViewMode = .always
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
            field.addAction(UIAction { [weak self] _ in self.map { $0.send(.string($0.field.text ?? "")) } }, for: .editingChanged)
            field.addAction(UIAction { [weak self] _ in self?.field.resignFirstResponder() }, for: .editingDidEndOnExit)
            place(field, below: true)
        case "DatePicker":
            day.datePickerMode = .date
            day.preferredDatePickerStyle = .compact
            day.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                send(.string(day.date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day().dateSeparator(.dash))))
            }, for: .valueChanged)
            place(day)
        default: break
        }
    }

    private func show(_ node: CardSession.Node) {
        let value = node.props["value"]
        switch node.type {
        case "Toggle": toggle.setOn(value == .bool(true), animated: window != nil)
        case "Picker":
            // The card's logic can change the options; the control follows them (its style stays the one it started with).
            if case .array(let items) = node.props["options"] { options = items }
            if let segments {
                let labels = options.map { UICardText.string($0["label"]) ?? "" }
                if (0..<segments.numberOfSegments).map({ segments.titleForSegment(at: $0) ?? "" }) != labels {
                    segments.removeAllSegments()
                    for (offset, label) in labels.enumerated() { segments.insertSegment(withTitle: label, at: offset, animated: false) }
                }
            }
            let index = options.firstIndex { $0["value"] == value }
            segments?.selectedSegmentIndex = index ?? UISegmentedControl.noSegment
            menu.configuration?.title = index.flatMap { UICardText.string(options[$0]["label"]) } ?? String(localized: "Choose")
            menu.menu = UIMenu(children: options.map { option in
                UIAction(title: UICardText.string(option["label"]) ?? "", state: option["value"] == value ? .on : .off) { [weak self] _ in self?.send(option["value"] ?? .null) }
            })
        case "Stepper":
            func number(_ key: String) -> Double? { if case .number(let n) = node.props[key] { NSDecimalNumber(decimal: n).doubleValue } else { nil } }
            stepper.minimumValue = number("min") ?? 0
            stepper.maximumValue = number("max") ?? 100
            stepper.stepValue = number("step") ?? 1
            if !stepper.isTracking { stepper.value = number("value") ?? stepper.minimumValue }
            count.text = [UICardText.string(value), UICardText.string(node.props["unit"])].compactMap { $0 }.joined(separator: " ")
        case "TextField":
            field.placeholder = UICardText.string(node.props["placeholder"])
            if !field.isFirstResponder { field.text = value?.string }
        case "DatePicker":
            if let raw = value?.string, let date = DayFormat.date(raw) { day.date = date }
            day.minimumDate = node.props["min"]?.string.flatMap(DayFormat.date)
            day.maximumDate = node.props["max"]?.string.flatMap(DayFormat.date)
        default: break
        }
    }
}
