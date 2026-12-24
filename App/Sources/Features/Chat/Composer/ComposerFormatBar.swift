import Lexical
import LexicalListPlugin
import UIKit

@MainActor
final class ComposerFormatBar: UIView {
    enum Item: String, CaseIterable {
        case heading, bold, italic, strikethrough, bulletList, numberedList, quote

        var symbol: String {
            switch self {
            case .heading: "textformat.size"
            case .bold: "bold"
            case .italic: "italic"
            case .strikethrough: "strikethrough"
            case .bulletList: "list.bullet"
            case .numberedList: "list.number"
            case .quote: "text.quote"
            }
        }

        var title: String {
            switch self {
            case .heading: String(localized: "Heading")
            case .bold: String(localized: "Bold")
            case .italic: String(localized: "Italic")
            case .strikethrough: String(localized: "Strikethrough")
            case .bulletList: String(localized: "Bulleted List")
            case .numberedList: String(localized: "Numbered List")
            case .quote: String(localized: "Quote")
            }
        }

        var format: TextFormatType? {
            switch self {
            case .bold: .bold
            case .italic: .italic
            case .strikethrough: .strikethrough
            default: nil
            }
        }
    }

    private weak var editor: Editor?
    private var buttons: [Item: UIButton] = [:]
    private(set) var active: Set<Item> = []
    var onChange: (() -> Void)?

    init(editor: Editor) {
        self.editor = editor
        super.init(frame: .zero)
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.heightAnchor.constraint(equalToConstant: 44),
        ])
        for item in Item.allCases {
            var configuration = UIButton.Configuration.plain()
            configuration.image = UIImage(systemName: item.symbol)
            configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
                .applying(UIImage.SymbolConfiguration(locale: Locale(identifier: "en")))
            configuration.background.cornerRadius = 10
            configuration.background.backgroundInsets = NSDirectionalEdgeInsets(top: 6, leading: 4, bottom: 6, trailing: 4)
            let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in self?.perform(item) })
            button.accessibilityLabel = item.title
            button.accessibilityIdentifier = "composer.format.\(item.rawValue)"
            button.widthAnchor.constraint(equalToConstant: 44).isActive = true
            buttons[item] = button
            stack.addArrangedSubview(button)
        }
        render()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func refresh() {
        var next: Set<Item> = []
        try? editor?.read {
            guard let selection = try getSelection() as? RangeSelection else { return }
            for item in Item.allCases {
                if let format = item.format, selection.hasFormat(type: format) { next.insert(item) }
            }
            let block = try selection.anchor.getNode().getTopLevelElement()
            if block is HeadingNode { next.insert(.heading) }
            if block is QuoteNode { next.insert(.quote) }
            switch (block as? ListNode)?.getListType() {
            case .bullet: next.insert(.bulletList)
            case .number: next.insert(.numberedList)
            default: break
            }
        }
        active = next
        render()
    }

    func perform(_ item: Item) {
        guard let editor else { return }
        refresh()
        let isOn = active.contains(item)
        switch item {
        case .bold, .italic, .strikethrough:
            if let format = item.format { editor.dispatchCommand(type: .formatText, payload: format) }
        case .bulletList, .numberedList:
            if isOn { removeList(editor) } else { editor.dispatchCommand(type: item == .bulletList ? .insertUnorderedList : .insertOrderedList) }
        case .heading, .quote:
            try? editor.update {
                guard let selection = try getSelection() as? RangeSelection else { return }
                setBlocksType(selection: selection) {
                    if isOn { return createParagraphNode() }
                    return item == .heading ? createHeadingNode(headingTag: .h1) : createQuoteNode()
                }
            }
        }
        refresh()
        onChange?()
    }

    // ListPlugin has no removeList handler; the caret's whole list goes back to paragraphs, keeping each item's text.
    private func removeList(_ editor: Editor) {
        try? editor.update {
            guard let selection = try getSelection() as? RangeSelection,
                  let list = try selection.anchor.getNode().getTopLevelElement() as? ListNode else { return }
            var anchor: Node = list
            for paragraph in try Self.paragraphs(of: list) {
                anchor = try anchor.insertAfter(nodeToInsert: paragraph)
            }
            try list.remove()
        }
    }

    // Nested lists sit inside their parent's items; each nested item becomes its own paragraph, in order.
    private static func paragraphs(of list: ListNode) throws -> [ParagraphNode] {
        var result: [ParagraphNode] = []
        for case let item as ListItemNode in list.getChildren() {
            let inline = item.getChildren().filter { !($0 is ListNode) }
            if !inline.isEmpty || !item.getChildren().contains(where: { $0 is ListNode }) {
                let paragraph = createParagraphNode()
                try paragraph.append(inline)
                result.append(paragraph)
            }
            for case let nested as ListNode in item.getChildren() {
                result += try paragraphs(of: nested)
            }
        }
        return result
    }

    // The one accent element on the bar is the format the caret is in.
    private func render() {
        for (item, button) in buttons {
            let isOn = active.contains(item)
            button.configuration?.baseForegroundColor = isOn ? .accent : .label
            button.configuration?.background.backgroundColor = isOn ? UIColor.accent.withAlphaComponent(0.12) : .clear
            button.accessibilityTraits = isOn ? [.button, .selected] : .button
        }
    }
}

final class ComposerGrabber: UIView {
    static let height: CGFloat = 20
    var onToggle: (() -> Void)?
    var onPan: ((UIPanGestureRecognizer) -> Void)?
    private let handle = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "composer.grabber"
        isAccessibilityElement = true
        accessibilityTraits = .button
        handle.backgroundColor = .tertiaryLabel
        handle.layer.cornerRadius = 2.5
        handle.isUserInteractionEnabled = false
        handle.translatesAutoresizingMaskIntoConstraints = false
        addSubview(handle)
        NSLayoutConstraint.activate([
            handle.centerXAnchor.constraint(equalTo: centerXAnchor),
            handle.centerYAnchor.constraint(equalTo: centerYAnchor),
            handle.widthAnchor.constraint(equalToConstant: 36),
            handle.heightAnchor.constraint(equalToConstant: 5),
        ])
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(pan(_:))))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func accessibilityActivate() -> Bool {
        onToggle?()
        return true
    }

    @objc private func tap() { onToggle?() }
    @objc private func pan(_ recognizer: UIPanGestureRecognizer) { onPan?(recognizer) }
}
