import SwiftUI
import UIKit

final class ChatBubbleView: UIView, UIContextMenuInteractionDelegate {
    enum Role: Equatable {
        case user
        case assistant(isFirst: Bool, isLast: Bool)
    }

    struct Content: Equatable {
        var text: String
        var role: Role
    }

    static let padding = UIEdgeInsets(top: 9, left: 14, bottom: 9, right: 14)

    let textView = ChatTextView()
    var menuActions: (() -> [UIMenuElement])?
    private var selectsAfterMenu = false

    var content: Content {
        didSet { if content != oldValue { render() } }
    }

    init(content: Content) {
        self.content = content
        super.init(frame: .zero)
        layer.cornerCurve = .continuous
        addSubview(textView)
        addInteraction(UIContextMenuInteraction(delegate: self))
        textView.onSelectionEnd = { [weak self] in self?.textView.isSelectable = false }
        textView.onCopy = { [weak self] in
            Toast.show(String(localized: "Copied"), style: .success)
            self?.textView.selection?.select(nil)
        }
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        render()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in self.render() }
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.updateColors() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    var plainText: String { ChatText.copyable(textView.attributedText.string) }

    func copyText() {
        if content.role == .user { MarkdownPlain.copy(content.text) } else { UIPasteboard.general.string = plainText }
        Toast.show(String(localized: "Copied"), style: .success)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let padding = Self.padding
        let text = textView.sizeThatFits(CGSize(width: max(1, size.width - padding.left - padding.right), height: .greatestFiniteMagnitude))
        return CGSize(width: text.width + padding.left + padding.right, height: text.height + padding.top + padding.bottom)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        textView.frame = bounds.inset(by: Self.padding)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard textView.selection?.range == nil else { return nil }
        let extra = menuActions?() ?? []
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            let text: [UIMenuElement] = [
                UIAction(title: String(localized: "Copy"), musubi: "doc.on.doc") { _ in self?.copyText() },
                UIAction(title: String(localized: "Select Text"), musubi: "selection.pin.in.out") { _ in
                    self?.selectsAfterMenu = true
                },
            ]
            return UIMenu(children: extra.isEmpty ? text : [UIMenu(options: .displayInline, children: text), UIMenu(options: .displayInline, children: extra)])
        })
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        preview
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        preview
    }

    // Handles and the edit menu need the bubble back in place, so selection waits for the menu to finish closing.
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration,
                                animator: (any UIContextMenuInteractionAnimating)?) {
        guard selectsAfterMenu else { return }
        selectsAfterMenu = false
        let begin = { [weak self] in
            guard let self, window != nil else { return }
            textView.isSelectable = true
            textView.selection?.selectAll()
        }
        if let animator { animator.addCompletion(begin) } else { begin() }
    }

    private var preview: UITargetedPreview {
        let parameters = UIPreviewParameters()
        parameters.visiblePath = outline()
        parameters.backgroundColor = .clear
        return UITargetedPreview(view: self, parameters: parameters)
    }

    private func outline() -> UIBezierPath {
        let (topLeft, bottomLeft): (CGFloat, CGFloat) = switch content.role {
        case .user: (18, 18)
        case .assistant(let isFirst, let isLast): (isFirst ? 18 : 6, isLast ? 18 : 6)
        }
        let box = bounds
        let path = UIBezierPath()
        path.move(to: CGPoint(x: box.minX + topLeft, y: box.minY))
        path.addArc(withCenter: CGPoint(x: box.maxX - 18, y: box.minY + 18), radius: 18, startAngle: -.pi / 2, endAngle: 0, clockwise: true)
        path.addArc(withCenter: CGPoint(x: box.maxX - 18, y: box.maxY - 18), radius: 18, startAngle: 0, endAngle: .pi / 2, clockwise: true)
        path.addArc(withCenter: CGPoint(x: box.minX + bottomLeft, y: box.maxY - bottomLeft), radius: bottomLeft, startAngle: .pi / 2, endAngle: .pi, clockwise: true)
        path.addArc(withCenter: CGPoint(x: box.minX + topLeft, y: box.minY + topLeft), radius: topLeft, startAngle: .pi, endAngle: .pi * 1.5, clockwise: true)
        path.close()
        return path
    }

    private func render() {
        switch content.role {
        case .user:
            textView.attributedText = ChatText.markdown(content.text, color: .white, traits: traitCollection,
                                                        secondary: UIColor.white.withAlphaComponent(0.75), link: .white)
            textView.tintColor = .white
            textView.quoteColor = UIColor.white.withAlphaComponent(0.55)
            cornerConfiguration = .uniformCorners(radius: 18)
            accessibilityIdentifier = nil
        case .assistant(let isFirst, let isLast):
            textView.attributedText = ChatText.markdown(content.text, color: .label, traits: traitCollection)
            textView.tintColor = .accent
            textView.quoteColor = UIColor.secondaryLabel.withAlphaComponent(0.5)
            cornerConfiguration = .corners(topLeftRadius: .fixed(isFirst ? 18 : 6), topRightRadius: 18,
                                           bottomLeftRadius: .fixed(isLast ? 18 : 6), bottomRightRadius: 18)
            accessibilityIdentifier = "assistant-bubble"
        }
        accessibilityLabel = plainText
        accessibilityCustomActions = [copyAction] + linkActions()
        updateColors()
        setNeedsLayout()
    }

    private var copyAction: UIAccessibilityCustomAction {
        UIAccessibilityCustomAction(name: String(localized: "Copy")) { [weak self] _ in
            self?.copyText()
            return true
        }
    }

    private func linkActions() -> [UIAccessibilityCustomAction] {
        var actions: [UIAccessibilityCustomAction] = []
        let text = textView.attributedText
        text.enumerateAttribute(.chatLink, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let url = value as? URL else { return }
            let title = ChatText.copyable(text.attributedSubstring(from: range).string)
            actions.append(UIAccessibilityCustomAction(name: title) { _ in
                UIApplication.shared.open(url)
                return true
            })
        }
        return actions
    }

    private func updateColors() {
        switch content.role {
        case .user:
            backgroundColor = .accent
            layer.borderWidth = 0
        case .assistant:
            backgroundColor = .cardBackground
            layer.borderWidth = 1
            let separator = UIColor.separator.resolvedColor(with: traitCollection)
            layer.borderColor = separator.withAlphaComponent(separator.cgColor.alpha * 0.3).cgColor
        }
    }
}

struct ChatBubble: UIViewRepresentable {
    var text: String
    var role: ChatBubbleView.Role
    var menuActions: (() -> [UIMenuElement])?

    func makeUIView(context: Context) -> ChatBubbleView {
        ChatBubbleView(content: .init(text: text, role: role))
    }

    func updateUIView(_ view: ChatBubbleView, context: Context) {
        view.content = .init(text: text, role: role)
        view.menuActions = menuActions
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ChatBubbleView, context: Context) -> CGSize? {
        let width = min(proposal.width ?? 10_000, 10_000)
        guard width > 0 else { return .zero }
        return uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
    }
}
