import UIKit

extension MediaViewerController {
    func configureChrome() {
        Self.style(close, symbol: "xmark", label: String(localized: "Close"))
        close.accessibilityIdentifier = "media-viewer-close"
        close.addAction(UIAction { [weak self] _ in self?.closeViewer() }, for: .primaryActionTriggered)
        Self.style(more, symbol: "ellipsis", label: String(localized: "More"))
        more.accessibilityIdentifier = "media-viewer-more"
        more.showsMenuAsPrimaryAction = true
        header.view.backgroundColor = .clear
        header.sizingOptions = .intrinsicContentSize
        addChild(header)
        caption.font = .preferredFont(forTextStyle: .subheadline)
        caption.adjustsFontForContentSizeCategory = true
        caption.textColor = UIColor(white: 0.95, alpha: 1)
        caption.numberOfLines = 3
        stripStack.axis = .horizontal
        stripStack.spacing = 6
        stripStack.alignment = .center
        strip.showsHorizontalScrollIndicator = false
        strip.addSubview(stripStack)
        counter.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        counter.textColor = UIColor(white: 0.71, alpha: 1)
        counter.textAlignment = .center
        counter.accessibilityIdentifier = "media-viewer-page"
        for item in [close, more, header.view!, caption, strip, counter] { view.addSubview(item) }
        header.didMove(toParent: self)
        if let primaryAction {
            var configuration = UIButton.Configuration.prominentGlass()
            configuration.title = primaryAction.title
            configuration.buttonSize = .large
            let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
                guard let self, let item = currentItem else { return }
                primaryAction.handler(item)
            })
            view.addSubview(button)
            primary = button
        }
    }

    func layoutChrome() {
        let safe = view.safeAreaInsets
        let width = view.bounds.width
        close.frame = CGRect(x: safe.left + Spacing.l, y: safe.top + 4, width: 44, height: 44)
        more.frame = CGRect(x: width - safe.right - Spacing.l - 44, y: safe.top + 4, width: 44, height: 44)
        header.view.frame = CGRect(x: close.frame.maxX + Spacing.m, y: close.frame.minY, width: more.frame.minX - close.frame.maxX - Spacing.m * 2, height: 44)
        var bottom = view.bounds.height - max(safe.bottom, Spacing.l)
        if let primary {
            primary.frame = CGRect(x: Spacing.l, y: bottom - 50, width: width - Spacing.l * 2, height: 50)
            bottom = primary.frame.minY - Spacing.m
        }
        if !counter.isHidden {
            counter.frame = CGRect(x: 0, y: bottom - 18, width: width, height: 18)
            bottom = counter.frame.minY - Spacing.s
        }
        if !strip.isHidden {
            strip.frame = CGRect(x: 0, y: bottom - 52, width: width, height: 52)
            let size = stripStack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
            stripStack.frame = CGRect(x: max(Spacing.l, (width - size.width) / 2), y: 0, width: size.width, height: 52)
            strip.contentSize = CGSize(width: stripStack.frame.maxX + Spacing.l, height: 52)
            bottom = strip.frame.minY - Spacing.s
        }
        if !caption.isHidden {
            let height = caption.sizeThatFits(CGSize(width: width - Spacing.l * 2, height: 80)).height
            caption.frame = CGRect(x: Spacing.l, y: bottom - height, width: width - Spacing.l * 2, height: height)
        }
    }

    func updateStrip() {
        strip.isHidden = items.count < 2
        guard items.count > 1 else { return }
        if stripStack.arrangedSubviews.count != items.count { buildStrip() }
        for (offset, tile) in stripStack.arrangedSubviews.enumerated() {
            let selected = offset == index
            for constraint in tile.constraints where [.width, .height].contains(constraint.firstAttribute) { constraint.constant = selected ? 48 : 40 }
            tile.layer.cornerRadius = selected ? 10 : 8
            tile.layer.borderWidth = selected ? 2 : 0
            tile.alpha = selected ? 1 : 0.55
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, stripStack.arrangedSubviews.indices.contains(index) else { return }
            strip.scrollRectToVisible(stripStack.arrangedSubviews[index].frame.insetBy(dx: -60, dy: 0), animated: true)
        }
    }

    private func buildStrip() {
        stripStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (offset, item) in items.enumerated() {
            let button = UIButton(type: .custom)
            if case let .image(source) = item.content {
                button.setImage(source.placeholder, for: .normal)
            } else {
                button.setImage(MusubiIcon.uiImage(for: "doc.text"), for: .normal)
                button.backgroundColor = UIColor(white: 0.16, alpha: 1)
            }
            button.imageView?.contentMode = .scaleAspectFill
            button.contentHorizontalAlignment = .fill
            button.contentVerticalAlignment = .fill
            button.clipsToBounds = true
            button.layer.borderColor = UIColor.accent.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)).cgColor
            button.accessibilityLabel = Self.counterText(index: offset, count: items.count)
            button.addAction(UIAction { [weak self] _ in self?.show(index: offset, animated: true) }, for: .primaryActionTriggered)
            button.widthAnchor.constraint(equalToConstant: 40).isActive = true
            button.heightAnchor.constraint(equalToConstant: 40).isActive = true
            stripStack.addArrangedSubview(button)
        }
    }

    func updateMenu() {
        guard let item = currentItem else { return }
        let image = currentImagePage.flatMap { $0.state == .loaded ? $0.displayedImage : nil }
        let actions: [UIMenuElement]
        if let menu {
            actions = menu(item, image)
        } else if case let .pdf(url) = item.content {
            actions = [Self.shareAction(items: [url], sourceView: more)]
        } else {
            actions = Self.standardActions(image: image, sourceView: more)
        }
        more.menu = UIMenu(children: actions)
        more.isHidden = actions.isEmpty
    }

    static func standardActions(image: UIImage?, sourceView: UIView) -> [UIMenuElement] {
        guard let image else { return [] }
        return [
            UIAction(title: String(localized: "Save to Photos"), image: MusubiIcon.uiImage(for: "square.and.arrow.down")) { _ in
                UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
                Toast.show(String(localized: "Saved to Photos"), style: .success)
            },
            shareAction(items: [image], sourceView: sourceView),
            UIAction(title: String(localized: "Copy"), image: MusubiIcon.uiImage(for: "doc.on.doc")) { _ in UIPasteboard.general.image = image },
        ]
    }

    static func shareAction(items: [Any], sourceView: UIView) -> UIAction {
        UIAction(title: String(localized: "Share…"), image: MusubiIcon.uiImage(for: "square.and.arrow.up")) { [weak sourceView] _ in
            guard let sourceView, let presenter = sourceView.window?.rootViewController?.topPresented else { return }
            let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
            activity.popoverPresentationController?.sourceView = sourceView
            presenter.present(activity, animated: true)
        }
    }

    func toggleChrome() {
        chromeVisible.toggle()
        setChrome(visible: chromeVisible, animated: true)
    }

    func setChrome(visible: Bool, animated: Bool) {
        let views: [UIView] = [close, more, header.view, caption, strip, counter] + (primary.map { [$0] } ?? [])
        UIView.animate(withDuration: animated && !UIAccessibility.isReduceMotionEnabled ? 0.18 : 0) {
            for item in views {
                item.alpha = visible ? 1 : 0
                item.isUserInteractionEnabled = visible
                item.accessibilityElementsHidden = !visible
            }
        }
    }

    private static func style(_ button: UIButton, symbol: String, label: String) {
        button.configuration?.image = MusubiIcon.assetName(for: symbol) == nil
            ? UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
            : MusubiIcon.glyph(for: symbol, side: 18)
        button.configuration?.baseForegroundColor = .white
        button.configuration?.cornerStyle = .capsule
        button.accessibilityLabel = label
    }
}

private extension UIViewController {
    var topPresented: UIViewController {
        presentedViewController.map { $0.isBeingDismissed ? self : $0.topPresented } ?? self
    }
}
