import LedgerPersistence
import UIKit

final class GroupPollComposerViewController: UITableViewController, UITextFieldDelegate {
    private enum Section: Int, CaseIterable { case question, options, rules }

    static let durations = [10, 30, 60, 120, 180, 360, 720, 1440]

    private var question = ""
    private var options = ["", ""]
    private var multi = true
    private var minutes = 30
    private var sending = false
    private let onSend: (GroupPollDraft) async throws -> Void

    init(onSend: @escaping (GroupPollDraft) async throws -> Void) {
        self.onSend = onSend
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "New Poll")
        tableView.backgroundColor = .pageBackground
        tableView.isEditing = true
        tableView.allowsSelectionDuringEditing = true
        tableView.keyboardDismissMode = .interactive
        tableView.register(GroupPollFieldCell.self, forCellReuseIdentifier: GroupPollFieldCell.reuse)
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "plain")
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.send() })
        navigationItem.rightBarButtonItem?.accessibilityLabel = String(localized: "Send")
        navigationItem.rightBarButtonItem?.accessibilityIdentifier = "group-poll-send"
        updateSend()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        (tableView.cellForRow(at: IndexPath(row: 0, section: Section.question.rawValue)) as? GroupPollFieldCell)?.field.becomeFirstResponder()
    }

    private var draft: GroupPollDraft? {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let choices = options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !text.isEmpty, choices.count >= 2 else { return nil }
        return GroupPollDraft(question: String(text.prefix(200)), multi: multi, closesInMinutes: minutes, options: choices.map { String($0.prefix(100)) })
    }

    private func updateSend() {
        navigationItem.rightBarButtonItem?.isEnabled = draft != nil && !sending
    }

    private func send() {
        guard let draft, !sending else { return }
        sending = true
        updateSend()
        Task { [weak self] in
            do {
                try await self?.onSend(draft)
            } catch {
                Toast.show(String(localized: "Couldn't send"), detail: NetworkFailure.message(error), style: .failure)
                self?.sending = false
                self?.updateSend()
            }
        }
    }

    override func numberOfSections(in tableView: UITableView) -> Int { Section.allCases.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section.allCases[section] {
        case .question: 1
        case .options: options.count + (options.count < GroupPoll.maxOptions ? 1 : 0)
        case .rules: 2
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section.allCases[section] {
        case .question: String(localized: "Question")
        case .options: String(localized: "Options")
        case .rules: String(localized: "Rules")
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        Section(rawValue: section) == .rules ? String(localized: "It also closes as soon as everyone using Nyatabi has voted.") : nil
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch Section.allCases[indexPath.section] {
        case .question:
            return field(indexPath, text: question, placeholder: String(localized: "What should we eat tonight?"), identifier: "group-poll-question")
        case .options where indexPath.row < options.count:
            return field(indexPath, text: options[indexPath.row], placeholder: String(localized: "Option \(indexPath.row + 1)"), identifier: "group-poll-option-\(indexPath.row)")
        case .options:
            let cell = plain(indexPath)
            var content = cell.defaultContentConfiguration()
            content.text = String(localized: "Add Option")
            content.textProperties.color = .accent
            content.image = MusubiIcon.uiImage(for: "plus", side: 18)
            cell.contentConfiguration = content
            cell.accessibilityIdentifier = "group-poll-add-row"
            return cell
        case .rules where indexPath.row == 0:
            let cell = plain(indexPath)
            var content = cell.defaultContentConfiguration()
            content.text = String(localized: "Multiple Choice")
            cell.contentConfiguration = content
            let toggle = UISwitch()
            toggle.isOn = multi
            toggle.addAction(UIAction { [weak self, weak toggle] _ in self?.multi = toggle?.isOn ?? true }, for: .valueChanged)
            cell.editingAccessoryView = toggle
            return cell
        case .rules:
            let cell = plain(indexPath)
            var content = cell.defaultContentConfiguration()
            content.text = String(localized: "Closes In")
            cell.contentConfiguration = content
            var configuration = UIButton.Configuration.plain()
            configuration.title = Self.label(minutes)
            configuration.baseForegroundColor = .secondaryLabel
            let button = UIButton(configuration: configuration)
            button.showsMenuAsPrimaryAction = true
            button.menu = UIMenu(children: Self.durations.map { value in
                UIAction(title: Self.label(value), state: value == minutes ? .on : .off) { [weak self] _ in
                    self?.minutes = value
                    self?.tableView.reloadRows(at: [indexPath], with: .none)
                }
            })
            button.sizeToFit()
            cell.editingAccessoryView = button
            return cell
        }
    }

    static func label(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide))
    }

    private func plain(_ indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "plain", for: indexPath)
        cell.backgroundColor = .cardBackground
        cell.editingAccessoryView = nil
        return cell
    }

    private func field(_ indexPath: IndexPath, text: String, placeholder: String, identifier: String) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: GroupPollFieldCell.reuse, for: indexPath) as? GroupPollFieldCell else { return UITableViewCell() }
        cell.backgroundColor = .cardBackground
        cell.field.text = text
        cell.field.placeholder = placeholder
        cell.field.accessibilityIdentifier = identifier
        cell.field.delegate = self
        cell.onChange = { [weak self, weak cell] value in
            guard let self, let cell, let path = tableView.indexPath(for: cell) else { return }
            if path.section == Section.question.rawValue { question = value } else if path.row < options.count { options[path.row] = value }
            updateSend()
        }
        return cell
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.section == Section.options.rawValue, indexPath.row == options.count else { return }
        options.append("")
        tableView.reloadSections([Section.options.rawValue], with: .automatic)
        (tableView.cellForRow(at: IndexPath(row: options.count - 1, section: indexPath.section)) as? GroupPollFieldCell)?.field.becomeFirstResponder()
        updateSend()
    }

    override func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle {
        indexPath.section == Section.options.rawValue && indexPath.row < options.count && options.count > 2 ? .delete : .none
    }

    override func tableView(_ tableView: UITableView, shouldIndentWhileEditingRowAt indexPath: IndexPath) -> Bool {
        self.tableView(tableView, editingStyleForRowAt: indexPath) != .none
    }

    override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete else { return }
        options.remove(at: indexPath.row)
        tableView.reloadSections([Section.options.rawValue], with: .automatic)
        updateSend()
    }

    override func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
        indexPath.section == Section.options.rawValue && indexPath.row < options.count
    }

    override func tableView(_ tableView: UITableView, targetIndexPathForMoveFromRowAt source: IndexPath, toProposedIndexPath proposed: IndexPath) -> IndexPath {
        guard proposed.section == Section.options.rawValue else { return source }
        return IndexPath(row: min(proposed.row, options.count - 1), section: proposed.section)
    }

    override func tableView(_ tableView: UITableView, moveRowAt source: IndexPath, to destination: IndexPath) {
        options.insert(options.remove(at: source.row), at: destination.row)
    }
}

final class GroupPollFieldCell: UITableViewCell {
    static let reuse = "field"
    let field = UITextField()
    var onChange: (String) -> Void = { _ in }

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.clearButtonMode = .whileEditing
        field.returnKeyType = .done
        field.addAction(UIAction { [weak self] _ in self?.onChange(self?.field.text ?? "") }, for: .editingChanged)
        field.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(field)
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: contentView.topAnchor),
            field.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            field.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            field.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
