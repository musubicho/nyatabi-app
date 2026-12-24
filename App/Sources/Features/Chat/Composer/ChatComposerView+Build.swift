import LedgerDomain
import LedgerPersistence
import MapKit
import UIKit

extension ChatComposerView {
    func buildSurfaces() {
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
    }

    func buildControls() {
        input.backgroundColor = .clear
        input.font = .appPreferredFont(forTextStyle: .body)
        input.adjustsFontForContentSizeCategory = true
        input.textColor = .label
        input.autocorrectionType = .no
        input.delegate = self
        input.accessibilityIdentifier = "composer.input"
        input.onPaste = { [weak self] pasteboard in self?.paste(from: pasteboard) ?? false }
        input.acceptsPastedImages = { [weak self] in self?.photoPicker.acceptsPhotos ?? false }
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
        floatingNotice.notice.onTap = { [weak self] in self?.onNoticeTap?() }
    }

    func buildHierarchy() {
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
        container.contentView.addSubview(floatingNotice)
        container.contentView.addSubview(attachSurface)
        container.contentView.addSubview(inputSurface)
        attachSurface.contentView.addSubview(attach)
        for view in [fullScreen.grabber, noticeView, editorView, hint, fullScreen.formatBar, accessoryBar, send] { inputSurface.contentView.addSubview(view) }
        accessoryBar.addSubview(modelButton)
        accessoryBar.addSubview(locationButton)
        for view in [chipRow, trailingSlot, chipStack, chipDivider, container, inputSurface, attachSurface, noticeView, floatingNotice, editorView, hint, fullScreen.grabber, fullScreen.formatBar, accessoryBar, send, attach, attachGlyph, modelButton, locationButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
    }

    func layoutChrome() {
        inputHeight = editorView.heightAnchor.constraint(equalToConstant: 44)
        accessoryHeight = accessoryBar.heightAnchor.constraint(equalToConstant: 0)
        modelLeading = modelButton.leadingAnchor.constraint(equalTo: accessoryBar.leadingAnchor, constant: 54)
        hintTop = hint.topAnchor.constraint(equalTo: editorView.topAnchor, constant: 13)
        hintLeading = hint.leadingAnchor.constraint(equalTo: editorView.leadingAnchor, constant: 21)
        noticeHeight = noticeView.heightAnchor.constraint(equalToConstant: 0)
        floatingNoticeHeight = floatingNotice.heightAnchor.constraint(equalToConstant: 0)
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
            floatingNotice.topAnchor.constraint(equalTo: container.topAnchor),
            floatingNotice.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            floatingNotice.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            floatingNoticeHeight,
            inputSurface.topAnchor.constraint(equalTo: floatingNotice.bottomAnchor, constant: 8),
            inputSurface.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            inputSurface.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
            attachSurface.widthAnchor.constraint(equalToConstant: 44),
            attachSurface.heightAnchor.constraint(equalToConstant: 44),
            attachSurface.bottomAnchor.constraint(equalTo: inputSurface.bottomAnchor),
        ])
    }

    func layoutInput() {
        NSLayoutConstraint.activate([
            fullScreen.grabber.topAnchor.constraint(equalTo: inputSurface.contentView.topAnchor),
            fullScreen.grabber.leadingAnchor.constraint(equalTo: inputSurface.contentView.leadingAnchor),
            fullScreen.grabber.trailingAnchor.constraint(equalTo: inputSurface.contentView.trailingAnchor),
            fullScreen.grabberHeight,
            noticeView.topAnchor.constraint(equalTo: fullScreen.grabber.bottomAnchor),
            noticeView.leadingAnchor.constraint(equalTo: inputSurface.contentView.leadingAnchor),
            noticeView.trailingAnchor.constraint(equalTo: inputSurface.contentView.trailingAnchor),
            noticeHeight,
            editorView.topAnchor.constraint(equalTo: noticeView.bottomAnchor),
            editorView.leadingAnchor.constraint(equalTo: inputSurface.contentView.leadingAnchor),
            editorView.trailingAnchor.constraint(equalTo: inputSurface.contentView.trailingAnchor),
            inputHeight,
            fullScreen.formatBar.topAnchor.constraint(equalTo: editorView.bottomAnchor),
            fullScreen.formatBar.leadingAnchor.constraint(equalTo: inputSurface.contentView.leadingAnchor),
            fullScreen.formatBar.trailingAnchor.constraint(equalTo: inputSurface.contentView.trailingAnchor),
            fullScreen.formatHeight,
            accessoryBar.topAnchor.constraint(equalTo: fullScreen.formatBar.bottomAnchor),
            accessoryBar.leadingAnchor.constraint(equalTo: inputSurface.contentView.leadingAnchor),
            accessoryBar.trailingAnchor.constraint(equalTo: inputSurface.contentView.trailingAnchor),
            accessoryBar.bottomAnchor.constraint(equalTo: inputSurface.contentView.bottomAnchor),
            accessoryHeight,
            hintLeading,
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
    }
}
