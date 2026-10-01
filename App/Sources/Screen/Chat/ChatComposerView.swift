import UIKit

final class ChatComposerView: UIView, UITextViewDelegate {
    private static let maximumInputHeight: CGFloat = 140
    private let container = UIVisualEffectView(effect: nil)
    private let edgeFade = ComposerEdgeFade()
    private let inputSurface = UIVisualEffectView(effect: nil)
    private let attachSurface = UIVisualEffectView(effect: nil)
    private let input = UITextView()
    private let hint = UILabel()
    private let noticeButton = UIButton(type: .system)
    private let noticePill = UIButton(type: .system)
    private let send = UIButton(type: .system)
    private let sendVisual = ChatComposerActionVisual()
    private let sendFeedback = UIImpactFeedbackGenerator(style: .medium)
    private let attach = UIButton(type: .system)
    private let attachGlyph = UIImageView()
    private let accessoryBar = UIView()
    private let modelButton = UIButton(type: .system)
    private var inputHeight: NSLayoutConstraint!
    private var accessoryHeight: NSLayoutConstraint!
    private var hintTop: NSLayoutConstraint!
    private var noticeHeight: NSLayoutConstraint!
    private var separateLayout: [NSLayoutConstraint] = []
    private var focusedLayout: [NSLayoutConstraint] = []
    private var attachPlacement: [NSLayoutConstraint] = []
    private var expanded = false
    private var measuredWidth: CGFloat = 0
    private lazy var dismissOnOutsideTouch = ComposerDismissGesture { [weak self] in
        self?.focusInput(false)
    }

    var onTextChange: ((String) -> Void)?
    var onFocusChange: ((Bool) -> Void)?
    var text: String {
        get { input.text }
        set { guard input.text != newValue else { return }; input.text = newValue; update() }
    }
    var placeholder: String {
        get { hint.text ?? "" }
        set { hint.text = newValue; input.accessibilityLabel = newValue }
    }
    var attachmentMenu: UIMenu? {
        get { attach.menu }
        set { attach.menu = newValue }
    }
    var targetMenu: UIMenu? {
        get { modelButton.menu }
        set { modelButton.menu = newValue; modelButton.showsMenuAsPrimaryAction = newValue != nil }
    }
    func sendOrigin() -> ChatSendOrigin? {
        guard let window, !UIAccessibility.isReduceMotionEnabled else { return nil }
        let text = input.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let range = (input.text as NSString).range(of: text)
        guard !text.isEmpty, range.location != NSNotFound,
              let start = input.position(from: input.beginningOfDocument, offset: range.location),
              let end = input.position(from: start, offset: range.length),
              let selection = input.textRange(from: start, to: end) else { return nil }
        let rect = input.selectionRects(for: selection).reduce(CGRect.null) { $0.union($1.rect) }
            .intersection(input.bounds)
        guard !rect.isNull, !rect.isEmpty,
              let textSnapshot = input.resizableSnapshotView(from: rect, afterScreenUpdates: false,
                                                            withCapInsets: .zero) else { return nil }
        // Match the bubble's padding without including the composer's empty space.
        let frame = input.convert(rect, to: window).insetBy(dx: -14, dy: -9)
        let snapshot = UIView(frame: CGRect(origin: .zero, size: frame.size))
        textSnapshot.frame = snapshot.bounds.insetBy(dx: 14, dy: 9)
        snapshot.addSubview(textSnapshot)
        return ChatSendOrigin(frame: frame, snapshot: snapshot)
    }

    func focusInput(_ focused: Bool) {
        guard focused != input.isFirstResponder else { return }
        if focused { input.becomeFirstResponder() } else { input.resignFirstResponder() }
    }
    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: (inputHeight?.constant ?? 44) + (accessoryHeight?.constant ?? 0) + (noticeHeight?.constant ?? 0) + 16)
    }

    var onSend: ((String) -> Void)?
    var onStop: (() -> Void)?
    var onNoticeTap: (() -> Void)?
    var onModelTap: (() -> Void)?
    var onHeightChange: (() -> Void)?

    var showsAttachments = true { didSet { if showsAttachments != oldValue { update() } } }
    var isStreaming = false { didSet { update() } }
    var isEnabled = true { didSet { update() } }
    var notice: String? { didSet { update() } }
    var noticeAction: String? { didSet { update() } }
    var modelTitle = "" { didSet { update() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        let containerEffect = UIGlassContainerEffect()
        containerEffect.spacing = 8
        container.effect = containerEffect
        for surface in [inputSurface, attachSurface] {
            let glass = UIGlassEffect(style: .regular)
            glass.isInteractive = true
            surface.effect = glass
        }
        inputSurface.cornerConfiguration = .capsule(maximumRadius: 26)
        attachSurface.cornerConfiguration = .capsule()

        input.backgroundColor = .clear
        input.font = .preferredFont(forTextStyle: .body)
        input.adjustsFontForContentSizeCategory = true
        input.textColor = .label
        input.autocorrectionType = .no
        input.delegate = self
        hint.text = "Ask Agent…"
        hint.font = input.font
        hint.textColor = .placeholderText
        hint.isUserInteractionEnabled = false

        attach.accessibilityLabel = "添加小票"
        send.accessibilityLabel = "发送给 AI"
        attach.tintColor = .label
        attach.showsMenuAsPrimaryAction = true
        attach.menu = UIMenu(children: [
            UIAction(title: "拍照", image: UIImage(systemName: "camera"), attributes: .disabled) { _ in },
            UIAction(title: "照片图库", image: UIImage(systemName: "photo.on.rectangle.angled"), attributes: .disabled) { _ in },
        ])
        attachGlyph.image = Self.plusImage(pointSize: 17)
        attachGlyph.tintColor = .label
        attachGlyph.contentMode = .center
        attachGlyph.isUserInteractionEnabled = false
        attach.addSubview(attachGlyph)

        sendVisual.translatesAutoresizingMaskIntoConstraints = false
        send.addSubview(sendVisual)
        send.addAction(UIAction { [weak self] _ in self?.submit() }, for: .primaryActionTriggered)

        var modelConfig = UIButton.Configuration.plain()
        modelConfig.imagePlacement = .trailing
        modelConfig.imagePadding = 4
        modelConfig.baseForegroundColor = .label
        modelConfig.image = UIImage(systemName: "chevron.up.chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
        modelButton.configuration = modelConfig
        modelButton.addAction(UIAction { [weak self] _ in self?.onModelTap?() }, for: .primaryActionTriggered)

        noticeButton.addAction(UIAction { [weak self] _ in self?.onNoticeTap?() }, for: .primaryActionTriggered)
        noticeButton.accessibilityIdentifier = "composer-notice"
        var pill = UIButton.Configuration.filled()
        pill.cornerStyle = .capsule
        pill.buttonSize = .small
        pill.baseBackgroundColor = .label
        pill.baseForegroundColor = .systemBackground
        noticePill.configuration = pill
        noticePill.isUserInteractionEnabled = false
        noticeButton.addSubview(noticePill)

        addSubview(edgeFade)
        addSubview(container)
        container.contentView.addSubview(noticeButton)
        container.contentView.addSubview(attachSurface)
        container.contentView.addSubview(inputSurface)
        attachSurface.contentView.addSubview(attach)
        for view in [input, hint, accessoryBar, send] { inputSurface.contentView.addSubview(view) }
        accessoryBar.addSubview(modelButton)
        for view in [container, inputSurface, attachSurface, noticeButton, noticePill, input, hint, accessoryBar, send, attach, attachGlyph, modelButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }

        inputHeight = input.heightAnchor.constraint(equalToConstant: 44)
        accessoryHeight = accessoryBar.heightAnchor.constraint(equalToConstant: 0)
        hintTop = hint.topAnchor.constraint(equalTo: input.topAnchor, constant: 13)
        noticeHeight = noticeButton.heightAnchor.constraint(equalToConstant: 0)
        separateLayout = [
            attachSurface.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            inputSurface.leadingAnchor.constraint(equalTo: attachSurface.trailingAnchor, constant: 8),
        ]
        focusedLayout = [
            attachSurface.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 22),
            inputSurface.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
        ]
        NSLayoutConstraint.activate(separateLayout + [
            container.topAnchor.constraint(equalTo: topAnchor),
            container.leadingAnchor.constraint(equalTo: leadingAnchor),
            container.trailingAnchor.constraint(equalTo: trailingAnchor),
            container.bottomAnchor.constraint(equalTo: bottomAnchor),
            noticeButton.topAnchor.constraint(equalTo: container.topAnchor),
            noticeButton.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            noticeButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            noticeHeight,
            noticePill.trailingAnchor.constraint(equalTo: noticeButton.trailingAnchor, constant: -Spacing.s),
            noticePill.centerYAnchor.constraint(equalTo: noticeButton.centerYAnchor),
            inputSurface.topAnchor.constraint(equalTo: noticeButton.bottomAnchor, constant: 8),
            inputSurface.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            inputSurface.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
            attachSurface.widthAnchor.constraint(equalToConstant: 44),
            attachSurface.heightAnchor.constraint(equalToConstant: 44),
            attachSurface.bottomAnchor.constraint(equalTo: inputSurface.bottomAnchor),
            input.topAnchor.constraint(equalTo: inputSurface.contentView.topAnchor),
            input.leadingAnchor.constraint(equalTo: inputSurface.contentView.leadingAnchor),
            input.trailingAnchor.constraint(equalTo: inputSurface.contentView.trailingAnchor),
            inputHeight,
            accessoryBar.topAnchor.constraint(equalTo: input.bottomAnchor),
            accessoryBar.leadingAnchor.constraint(equalTo: inputSurface.contentView.leadingAnchor),
            accessoryBar.trailingAnchor.constraint(equalTo: inputSurface.contentView.trailingAnchor),
            accessoryBar.bottomAnchor.constraint(equalTo: inputSurface.contentView.bottomAnchor),
            accessoryHeight,
            hint.leadingAnchor.constraint(equalTo: input.leadingAnchor, constant: 21),
            hintTop,
            hint.trailingAnchor.constraint(lessThanOrEqualTo: send.leadingAnchor),
            send.trailingAnchor.constraint(equalTo: inputSurface.contentView.trailingAnchor),
            send.bottomAnchor.constraint(equalTo: inputSurface.contentView.bottomAnchor),
            send.widthAnchor.constraint(equalToConstant: 44),
            send.heightAnchor.constraint(equalToConstant: 44),
            sendVisual.centerXAnchor.constraint(equalTo: send.centerXAnchor),
            sendVisual.centerYAnchor.constraint(equalTo: send.centerYAnchor),
            sendVisual.widthAnchor.constraint(equalToConstant: 30),
            sendVisual.heightAnchor.constraint(equalToConstant: 30),
            attachGlyph.centerXAnchor.constraint(equalTo: attach.centerXAnchor),
            attachGlyph.centerYAnchor.constraint(equalTo: attach.centerYAnchor),
            modelButton.leadingAnchor.constraint(equalTo: accessoryBar.leadingAnchor, constant: 54),
            modelButton.centerYAnchor.constraint(equalTo: send.centerYAnchor),
            modelButton.heightAnchor.constraint(equalToConstant: 44),
            modelButton.trailingAnchor.constraint(lessThanOrEqualTo: send.leadingAnchor, constant: -2),
        ])
        placeAttach()
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        edgeFade.frame = CGRect(x: 0, y: -20, width: bounds.width,
                                height: bounds.height + 20 + (window?.safeAreaInsets.bottom ?? 0))
        if abs(input.bounds.width - measuredWidth) > 0.5 {
            measuredWidth = input.bounds.width
            update()
        }
    }

    func attachScrollEdge(to scrollView: UIScrollView) {
        scrollView.addGestureRecognizer(dismissOnOutsideTouch)
        interactions.filter { $0 is UIScrollEdgeElementContainerInteraction }.forEach(removeInteraction)
        scrollView.bottomEdgeEffect.isHidden = true
    }

    func clear() {
        input.text = ""
        update()
    }

    func textViewDidChange(_ textView: UITextView) { update(); onTextChange?(input.text) }
    func textViewDidBeginEditing(_ textView: UITextView) { update(); onFocusChange?(true) }
    func textViewDidEndEditing(_ textView: UITextView) { update(); onFocusChange?(false) }

    private static func plusImage(pointSize: CGFloat) -> UIImage? {
        UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: pointSize > 15 ? .medium : .regular))
    }

    private func placeAttach() {
        NSLayoutConstraint.deactivate(attachPlacement)
        let host = expanded ? inputSurface.contentView : attachSurface.contentView
        let frame = attach.convert(attach.bounds, to: host)
        host.addSubview(attach)
        if !attach.bounds.isEmpty { attach.frame = frame }
        attachPlacement = [
            attach.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: expanded ? 6 : 0),
            attach.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            attach.widthAnchor.constraint(equalToConstant: 44),
            attach.heightAnchor.constraint(equalToConstant: 44),
        ]
        NSLayoutConstraint.activate(attachPlacement)
    }

    private func submit() {
        if isStreaming {
            onStop?()
        } else {
            let text = input.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            sendFeedback.impactOccurred()
            onSend?(text)
        }
    }

    private func update() {
        let nowExpanded = input.isFirstResponder
        let expansionChanged = expanded != nowExpanded
        if expansionChanged && window != nil { layoutIfNeeded() }
        expanded = nowExpanded
        if expansionChanged {
            attachSurface.isUserInteractionEnabled = !expanded
            if !expanded { placeAttach() }
        }

        NSLayoutConstraint.deactivate(separateLayout + focusedLayout)
        NSLayoutConstraint.activate(expanded || !showsAttachments ? focusedLayout : separateLayout)
        attachSurface.isHidden = !showsAttachments
        attach.isHidden = !showsAttachments
        input.isEditable = isEnabled
        hint.isHidden = !input.text.isEmpty
        let hasContent = !input.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        send.accessibilityLabel = isStreaming ? "停止生成" : "发送给 AI"
        send.isEnabled = isEnabled && (isStreaming || hasContent)
        if send.isEnabled && !isStreaming { sendFeedback.prepare() }
        sendVisual.render(isStreaming ? .stop : .send)
        sendVisual.alpha = send.isEnabled ? 1 : 0.35

        noticePill.configuration?.title = noticeAction
        noticePill.isHidden = noticeAction == nil
        if noticeAction == nil {
            noticeButton.configuration = nil
            noticeButton.titleLabel?.font = .systemFont(ofSize: 13)
            noticeButton.titleLabel?.numberOfLines = 0
            noticeButton.setTitle(notice, for: .normal)
            noticeButton.setTitleColor(.tintColor, for: .normal)
            noticeButton.contentHorizontalAlignment = .center
        } else {
            noticeButton.configuration = noticeConfiguration()
            noticeButton.contentHorizontalAlignment = .leading
        }
        noticeButton.accessibilityLabel = notice
        noticeButton.accessibilityValue = noticeAction
        let noticeSize = noticeButton.sizeThatFits(CGSize(width: max(1, bounds.width - 40), height: .greatestFiniteMagnitude))
        noticeHeight.constant = (notice ?? "").isEmpty ? 0 : max(44, noticeSize.height + 12)

        modelButton.configuration?.title = modelTitle
        modelButton.isHidden = !expanded || modelTitle.isEmpty
        accessoryHeight.constant = expanded ? 44 : 0
        let verticalInset = expanded ? 13 : max(0, (44 - input.font!.lineHeight) / 2)
        input.textContainerInset = UIEdgeInsets(top: verticalInset, left: 16, bottom: verticalInset, right: expanded ? 16 : 46)
        hintTop.constant = verticalInset
        let height = input.sizeThatFits(CGSize(width: max(1, input.bounds.width), height: .greatestFiniteMagnitude)).height
        inputHeight.constant = min(Self.maximumInputHeight, max(expanded ? 68 : 44, height))
        input.isScrollEnabled = height > Self.maximumInputHeight
        setNeedsLayout()
        invalidateIntrinsicContentSize()
        onHeightChange?()

        guard expansionChanged else { return }
        if window != nil && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.24, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
                self.layoutIfNeeded()
            } completion: { finished in
                if finished && self.expanded == nowExpanded { self.completeTransition() }
            }
        } else {
            layoutIfNeeded()
            completeTransition()
        }
    }

    private func noticeConfiguration() -> UIButton.Configuration {
        var config = UIButton.Configuration.plain()
        config.title = notice
        config.titleLineBreakMode = .byWordWrapping
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .systemFont(ofSize: 13)
            return attributes
        }
        config.baseForegroundColor = .label
        config.image = UIImage(systemName: "sparkles", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))?
            .withTintColor(.accent, renderingMode: .alwaysOriginal)
        config.imagePadding = Spacing.s
        config.background.backgroundColor = .cardBackground
        config.background.cornerRadius = Spacing.radius
        config.contentInsets = NSDirectionalEdgeInsets(top: Spacing.s, leading: Spacing.m, bottom: Spacing.s,
                                                       trailing: Spacing.m + noticePill.intrinsicContentSize.width)
        return config
    }

    private func completeTransition() {
        attachGlyph.image = Self.plusImage(pointSize: expanded ? 14 : 17)
        UIView.performWithoutAnimation {
            if expanded { placeAttach() }
            attach.layoutIfNeeded()
        }
    }
}

// Same cosine fade as lody-ios's LodyEdgeFade; only the opaque tail stretches.
private final class ComposerEdgeFade: UIView {
    private static let fadeMask: UIImage = {
        let height: CGFloat = 60
        let colors = (0...24).map { step in
            UIColor(white: 0, alpha: (1 - cos(.pi * CGFloat(step) / 24)) / 2).cgColor
        }
        let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil)!
        return UIGraphicsImageRenderer(size: CGSize(width: 1, height: height + 1)).image { context in
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: height), options: [])
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: height, width: 1, height: 1))
        }.resizableImage(withCapInsets: UIEdgeInsets(top: height, left: 0, bottom: 0, right: 0), resizingMode: .stretch)
    }()
    private let fadeMask = UIImageView(image: ComposerEdgeFade.fadeMask)

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        backgroundColor = .pageBackground
        alpha = 0.85
        mask = fadeMask
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        fadeMask.frame = bounds
    }
}

// Observe taps without claiming the gesture, so selection, scrolling and
// context menus keep receiving the original touch sequence. Dismissing on
// touch-down shifts the list under the finger, so a card button's touch-up
// lands outside it; dismiss after the tap ends instead.
private final class ComposerDismissGesture: UIGestureRecognizer {
    private let dismiss: () -> Void
    private var start: CGPoint?

    init(dismiss: @escaping () -> Void) {
        self.dismiss = dismiss
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        start = touches.first?.location(in: nil)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let start, let point = touches.first?.location(in: nil), hypot(point.x - start.x, point.y - start.y) > 10 else { return }
        state = .failed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        DispatchQueue.main.async(execute: dismiss)
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = .failed
    }

    override func reset() {
        start = nil
    }
}
