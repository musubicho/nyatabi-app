import LedgerDomain
import LedgerPersistence
import MapKit
import UIKit

final class ChatComposerView: UIView, UITextViewDelegate {
    private static let maximumInputHeight: CGFloat = 140
    var attachmentLimit = MessageAttachments.placeLimit
    var sendLabel = String(localized: "Send to Musubi") {
        didSet { update() }
    }
    private let container = UIVisualEffectView(effect: nil)
    private let edgeFade = ComposerEdgeFade()
    private let inputSurface = UIVisualEffectView(effect: nil)
    private let attachSurface = UIVisualEffectView(effect: nil)
    let input = ComposerTextView()
    private let hint = UILabel()
    private let noticeView = ComposerNoticeView()
    private let send = UIButton(type: .system)
    private let sendVisual = ChatComposerActionVisual()
    private let sendFeedback = UIImpactFeedbackGenerator(style: .medium)
    private let attach = UIButton(type: .system)
    private let locationButton = UIButton(type: .system)
    private let attachGlyph = UIImageView()
    private let accessoryBar = UIView()
    private let modelButton = UIButton(type: .system)
    private let chipRow = UIScrollView()
    private let chipStack = UIStackView()
    private let chipDivider = UIView()
    private let trailingSlot = UIView()
    private var chipRowHeight: NSLayoutConstraint!
    private lazy var photoPicker = ComposerPhotoPicker(composer: self)
    private(set) lazy var placesPicker = ComposerPlaces(composer: self)
    private(set) var attachments: [ComposerAttachment] = []
    private var inputHeight: NSLayoutConstraint!
    private var accessoryHeight: NSLayoutConstraint!
    private var modelLeading: NSLayoutConstraint!
    private var hintTop: NSLayoutConstraint!
    private var noticeHeight: NSLayoutConstraint!
    private var separateLayout: [NSLayoutConstraint] = []
    private var focusedLayout: [NSLayoutConstraint] = []
    private var attachPlacement: [NSLayoutConstraint] = []
    private var expanded = false
    private var dropPlaceholder: String?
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
    var attachmentActions: (() -> [UIAction])?
    var attachmentLabel: String? {
        get { attach.accessibilityLabel }
        set { attach.accessibilityLabel = newValue }
    }
    var photoActions: () -> [UIAction] { { [weak self] in self?.photoPicker.actions ?? [] } }
    var attachmentMenuActions: () -> [UIAction] { { [weak self] in
        guard let self else { return [] }
        return photoPicker.actions + [placesPicker.action]
    } }
    var placeRegion: (() async -> MKCoordinateRegion?)?
    var placeLedgerId: (() -> EntityID?)?
    var agentImages: [AgentImage] { attachments.compactMap {
        guard case .photo(_, let jpeg, _) = $0.content else { return nil }
        return AgentImage(mimeType: "image/jpeg", data: jpeg)
    } }
    var agentPlaces: [Candidate] { attachments.compactMap {
        guard case .place(let place) = $0.content else { return nil }
        return place
    } }
    var isLoadingPlaces: Bool { attachments.contains { if case .resolving = $0.content { true } else { false } } }
    var hasUnresolvedPlaces: Bool { attachments.contains {
        switch $0.content { case .resolving, .failed: true; default: false }
    } }
    var presenter: UIViewController? {
        sequence(first: self as UIResponder?, next: { $0?.next }).lazy.compactMap { $0 as? UIViewController }.first
    }
    var onAttachmentsChange: (() -> Void)?
    var retainedPhotoCount = 0 { didSet { update() } }
    var attachmentCount: Int { attachments.count + retainedPhotoCount }
    var onLocationChange: ((Bool) -> Void)?
    var sharesLocation = false { didSet { update() } }
    var showsLocation = false { didSet { update() } }
    var leadingChip: UIView? {
        didSet {
            guard leadingChip !== oldValue else { return }
            if oldValue?.superview === chipStack { oldValue?.removeFromSuperview() }
            if let leadingChip { chipStack.insertArrangedSubview(leadingChip, at: 0) }
            update()
        }
    }
    var trailingAccessory: UIView? {
        didSet {
            guard trailingAccessory !== oldValue else { return }
            if oldValue?.superview === trailingSlot { oldValue?.removeFromSuperview() }
            if let trailingAccessory {
                trailingAccessory.translatesAutoresizingMaskIntoConstraints = false
                trailingSlot.addSubview(trailingAccessory)
                NSLayoutConstraint.activate([
                    trailingAccessory.topAnchor.constraint(equalTo: trailingSlot.topAnchor),
                    trailingAccessory.leadingAnchor.constraint(equalTo: trailingSlot.leadingAnchor),
                    trailingAccessory.trailingAnchor.constraint(equalTo: trailingSlot.trailingAnchor),
                    trailingAccessory.bottomAnchor.constraint(equalTo: trailingSlot.bottomAnchor),
                ])
            }
            update()
        }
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
        CGSize(width: UIView.noIntrinsicMetric, height: (inputHeight?.constant ?? 44) + (accessoryHeight?.constant ?? 0) + (noticeHeight?.constant ?? 0)
            + (chipRowHeight?.constant ?? 0) + 16)
    }

    var onSend: ((String) -> Void)?
    var onStop: (() -> Void)?
    var onNoticeTap: (() -> Void)?
    var onModelTap: (() -> Void)?
    var onHeightChange: (() -> Void)?

    var showsAttachments = true { didSet { if showsAttachments != oldValue { update() } } }
    var isStreaming = false { didSet { update() } }
    var isEnabled = true { didSet { update() } }
    var canSend = true { didSet { update() } }
    var notice: String? { didSet { update() } }
    var noticeSymbol: String {
        get { noticeView.symbol }
        set { noticeView.symbol = newValue }
    }
    var noticeAction: String? { didSet { update() } }
    var modelTitle = "" { didSet { update() } }
    var showsEdgeFade = true { didSet { edgeFade.isHidden = !showsEdgeFade } }
    var placeholderFadeDuration: TimeInterval = 0.25
    var hidesPlaceholder = false {
        didSet {
            guard hidesPlaceholder != oldValue else { return }
            UIView.animate(withDuration: hidesPlaceholder ? 0 : placeholderFadeDuration) { self.hint.alpha = self.hidesPlaceholder ? 0 : 1 }
        }
    }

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
        input.accessibilityIdentifier = "composer.input"
        input.onPaste = { [weak self] providers, text in self?.placesPicker.paste(providers, text: text) ?? false }
        addInteraction(UIDropInteraction(delegate: placesPicker))
        input.addInteraction(UIDropInteraction(delegate: placesPicker))
        hint.text = "Ask Agent…"
        hint.font = input.font
        hint.textColor = .placeholderText
        hint.isUserInteractionEnabled = false

        attach.accessibilityLabel = String(localized: "Add Receipt")
        send.accessibilityLabel = sendLabel
        attach.tintColor = .label
        attach.addAction(UIAction { [weak self] _ in self?.showAttachmentMenu() }, for: .primaryActionTriggered)
        attachGlyph.image = Self.plusImage(pointSize: 17)
        attachGlyph.tintColor = .label
        attachGlyph.contentMode = .center
        attachGlyph.isUserInteractionEnabled = false
        attach.addSubview(attachGlyph)
        accessoryBar.clipsToBounds = true

        locationButton.accessibilityLabel = String(localized: "Share Location Automatically")
        locationButton.accessibilityIdentifier = "chat.locationToggle"
        locationButton.configuration = .plain()
        locationButton.configuration?.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 10, weight: .regular)
        locationButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            sharesLocation.toggle()
            onLocationChange?(sharesLocation)
        }, for: .primaryActionTriggered)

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

        noticeView.onTap = { [weak self] in self?.onNoticeTap?() }

        addSubview(edgeFade)
        addSubview(chipRow)
        addSubview(trailingSlot)
        addSubview(container)
        chipRow.showsHorizontalScrollIndicator = false
        chipRow.addSubview(chipStack)
        chipStack.alignment = .center
        chipStack.spacing = 8
        chipStack.addArrangedSubview(chipDivider)
        chipDivider.backgroundColor = .separator
        container.contentView.addSubview(noticeView)
        container.contentView.addSubview(attachSurface)
        container.contentView.addSubview(inputSurface)
        attachSurface.contentView.addSubview(attach)
        for view in [input, hint, accessoryBar, send] { inputSurface.contentView.addSubview(view) }
        accessoryBar.addSubview(modelButton)
        accessoryBar.addSubview(locationButton)
        for view in [chipRow, trailingSlot, chipStack, chipDivider, container, inputSurface, attachSurface, noticeView, input, hint, accessoryBar, send, attach, attachGlyph, modelButton, locationButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }

        inputHeight = input.heightAnchor.constraint(equalToConstant: 44)
        accessoryHeight = accessoryBar.heightAnchor.constraint(equalToConstant: 0)
        modelLeading = modelButton.leadingAnchor.constraint(equalTo: accessoryBar.leadingAnchor, constant: 54)
        hintTop = hint.topAnchor.constraint(equalTo: input.topAnchor, constant: 13)
        noticeHeight = noticeView.heightAnchor.constraint(equalToConstant: 0)
        chipRowHeight = chipRow.heightAnchor.constraint(equalToConstant: 0)
        // While a send flies the composer in a fixed frame, the row collapses without dragging the input up.
        let chipRowTop = chipRow.topAnchor.constraint(equalTo: topAnchor)
        chipRowTop.priority = .defaultHigh
        let emptySlot = [trailingSlot.widthAnchor.constraint(equalToConstant: 0), trailingSlot.heightAnchor.constraint(equalToConstant: 0)]
        emptySlot.forEach { $0.priority = .fittingSizeLevel }
        NSLayoutConstraint.activate(emptySlot)
        separateLayout = [
            attachSurface.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            inputSurface.leadingAnchor.constraint(equalTo: attachSurface.trailingAnchor, constant: 8),
        ]
        focusedLayout = [
            attachSurface.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 22),
            inputSurface.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
        ]
        NSLayoutConstraint.activate(separateLayout + [
            chipRow.leadingAnchor.constraint(equalTo: leadingAnchor),
            chipRow.trailingAnchor.constraint(equalTo: trailingSlot.leadingAnchor),
            trailingSlot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            trailingSlot.centerYAnchor.constraint(equalTo: chipRow.centerYAnchor),
            chipRowTop,
            chipRowHeight,
            chipStack.leadingAnchor.constraint(equalTo: chipRow.contentLayoutGuide.leadingAnchor, constant: 16),
            chipStack.trailingAnchor.constraint(equalTo: chipRow.contentLayoutGuide.trailingAnchor, constant: -16),
            chipStack.topAnchor.constraint(equalTo: chipRow.contentLayoutGuide.topAnchor),
            chipStack.bottomAnchor.constraint(equalTo: chipRow.contentLayoutGuide.bottomAnchor),
            chipStack.heightAnchor.constraint(equalTo: chipRow.frameLayoutGuide.heightAnchor),
            chipDivider.widthAnchor.constraint(equalToConstant: 1),
            chipDivider.heightAnchor.constraint(equalToConstant: 20),
            container.topAnchor.constraint(equalTo: chipRow.bottomAnchor),
            container.leadingAnchor.constraint(equalTo: leadingAnchor),
            container.trailingAnchor.constraint(equalTo: trailingAnchor),
            container.bottomAnchor.constraint(equalTo: bottomAnchor),
            noticeView.topAnchor.constraint(equalTo: container.topAnchor),
            noticeView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            noticeView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            noticeHeight,
            inputSurface.topAnchor.constraint(equalTo: noticeView.bottomAnchor, constant: 8),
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
            locationButton.leadingAnchor.constraint(equalTo: accessoryBar.leadingAnchor, constant: 50),
            locationButton.centerYAnchor.constraint(equalTo: accessoryBar.centerYAnchor),
            locationButton.widthAnchor.constraint(equalToConstant: 44),
            locationButton.heightAnchor.constraint(equalToConstant: 44),
            modelLeading,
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
        restoreAttachments([])
        input.undoManager?.removeAllActions()
    }

    func restoreAttachments(_ saved: [ComposerAttachment]) {
        placesPicker.cancelAll()
        attachments = saved.filter { switch $0.content { case .resolving, .failed: false; default: true } }
        chipStack.arrangedSubviews.filter { $0 is ComposerAttachmentChip }.forEach { $0.removeFromSuperview() }
        for attachment in attachments { insertChip(attachment) }
        attachmentsChanged()
    }

    func addAttachment(_ image: UIImage, capturedAt: Date) {
        guard attachmentCount < attachmentLimit, let attachment = ComposerAttachment(image, capturedAt: capturedAt) else { return }
        _ = addAttachment(attachment)
    }

    @discardableResult
    func addAttachment(_ attachment: ComposerAttachment) -> Bool {
        guard attachmentCount < attachmentLimit else {
            Toast.show(String(localized: "You can attach up to \(attachmentLimit) items."), style: .failure)
            return false
        }
        if case .place(let place) = attachment.content,
           let existing = attachments.first(where: { if case .place(let other) = $0.content { other.representsSamePlace(as: place) } else { false } }) {
            highlightAttachment(existing.id)
            Toast.show(String(localized: "\(place.name) is already attached."))
            return false
        }
        attachments.append(attachment)
        insertChip(attachment)
        if case .resolving = attachment.content {} else { registerAddedAttachment(attachment) }
        attachmentsChanged()
        chipRow.layoutIfNeeded()
        guard let chip = chipStack.arrangedSubviews.last else { return true }
        chipRow.scrollRectToVisible(chip.convert(chip.bounds, to: chipRow), animated: true)
        return true
    }

    func replaceAttachment(_ attachment: ComposerAttachment) {
        guard let index = attachments.firstIndex(where: { $0.id == attachment.id }) else { return }
        let previous = attachments[index]
        if case .place = previous.content {
            input.undoManager?.registerUndo(withTarget: self) { $0.replaceAttachment(previous) }
        }
        attachments[index] = attachment
        (chipStack.arrangedSubviews.first { ($0 as? ComposerAttachmentChip)?.attachmentId == attachment.id } as? ComposerAttachmentChip)?.configure(attachment)
        attachmentsChanged()
    }

    func removeAttachment(_ id: UUID) {
        placesPicker.cancel(id)
        if let index = attachments.firstIndex(where: { $0.id == id }) {
            let attachment = attachments[index]
            switch attachment.content {
            case .photo, .place:
                input.undoManager?.registerUndo(withTarget: self) { $0.reinsertAttachment(attachment, at: index) }
            default: break
            }
        }
        attachments.removeAll { $0.id == id }
        chipStack.arrangedSubviews.first { ($0 as? ComposerAttachmentChip)?.attachmentId == id }?.removeFromSuperview()
        attachmentsChanged()
    }

    func registerAddedAttachment(_ attachment: ComposerAttachment) {
        input.undoManager?.registerUndo(withTarget: self) { $0.removeAttachment(attachment.id) }
    }

    private func reinsertAttachment(_ attachment: ComposerAttachment, at index: Int) {
        guard !attachments.contains(where: { $0.id == attachment.id }) else { return }
        let index = min(index, attachments.count)
        attachments.insert(attachment, at: index)
        insertChip(attachment)
        if let chip = chipStack.arrangedSubviews.last {
            chipStack.insertArrangedSubview(chip, at: index + (leadingChip == nil ? 0 : 1))
        }
        registerAddedAttachment(attachment)
        attachmentsChanged()
    }

    private func insertChip(_ attachment: ComposerAttachment) {
        let chip = ComposerAttachmentChip(attachment, onOpen: { [weak self] in self?.placesPicker.open(attachment.id) },
                                          onRemove: { [weak self] in self?.removeAttachment(attachment.id) })
        chipStack.addArrangedSubview(chip)
    }

    private func attachmentsChanged() {
        update()
        onAttachmentsChange?()
    }

    func highlightAttachment(_ id: UUID) {
        guard let chip = chipStack.arrangedSubviews.first(where: { ($0 as? ComposerAttachmentChip)?.attachmentId == id }) else { return }
        chipRow.scrollRectToVisible(chip.convert(chip.bounds, to: chipRow), animated: !UIAccessibility.isReduceMotionEnabled)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        UIView.animate(withDuration: 0.15, animations: { chip.alpha = 0.45 }) { _ in
            UIView.animate(withDuration: 0.2) { chip.alpha = 1 }
        }
    }

    func showPlaceDropTarget(_ visible: Bool) {
        inputSurface.layer.borderWidth = visible ? 2 : 0
        inputSurface.layer.borderColor = UIColor.accent.cgColor
        if visible, dropPlaceholder == nil {
            dropPlaceholder = hint.text
            hint.text = String(localized: "Drop to attach places")
        } else if !visible, let dropPlaceholder {
            hint.text = dropPlaceholder
            self.dropPlaceholder = nil
        }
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

    private func showAttachmentMenu() {
        guard showsAttachments, isEnabled, let actions = attachmentActions?() else { return }
        DropletMenu.present(actions, from: expanded ? attach : attachSurface, glyph: attachGlyph.image)
    }

    private func submit() {
        if isStreaming {
            onStop?()
        } else {
            let text = input.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !hasUnresolvedPlaces, !text.isEmpty || attachmentCount > 0 else { return }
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
        attach.isAccessibilityElement = showsAttachments
        attach.isEnabled = showsAttachments && isEnabled
        locationButton.isHidden = !expanded || !showsLocation
        locationButton.isEnabled = isEnabled
        locationButton.accessibilityValue = sharesLocation ? String(localized: "On") : String(localized: "Off")
        locationButton.accessibilityTraits = sharesLocation ? [.button, .selected] : [.button]
        locationButton.configuration?.image = MusubiIcon.glyph(for: "location", side: 10)
        locationButton.configuration?.baseForegroundColor = sharesLocation ? .systemBlue : .label
        modelLeading.constant = showsLocation ? 98 : 54
        input.isEditable = isEnabled
        hint.isHidden = !input.text.isEmpty
        let hasContent = !input.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        send.accessibilityLabel = isStreaming ? String(localized: "Stop") : sendLabel
        send.isEnabled = isEnabled && (isStreaming || (canSend && !hasUnresolvedPlaces && (hasContent || attachmentCount > 0)))
        if send.isEnabled && !isStreaming { sendFeedback.prepare() }
        sendVisual.render(isStreaming ? .stop : .send)
        sendVisual.alpha = send.isEnabled ? 1 : 0.35

        let showsChips = leadingChip != nil || !attachments.isEmpty
        chipRow.isHidden = !showsChips
        trailingSlot.isHidden = !showsChips
        chipRowHeight.constant = showsChips ? 44 : 0
        chipDivider.isHidden = leadingChip == nil || attachments.isEmpty
        noticeView.configure(text: notice, action: noticeAction)
        noticeHeight.constant = (notice ?? "").isEmpty ? 0 : ComposerNoticeView.height
        noticeView.isHidden = (notice ?? "").isEmpty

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
