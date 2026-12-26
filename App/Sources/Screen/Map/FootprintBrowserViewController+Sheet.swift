import UIKit

extension FootprintBrowserViewController: UISheetPresentationControllerDelegate, UINavigationControllerDelegate {
    private static let compactDetent = UISheetPresentationController.Detent.Identifier("footprint-compact")

    func configurePanel(_ panel: FootprintBrowserPanelController) {
        panel.onSelect = { [weak self] in self?.select($0) }
        panel.menu = { [weak self] in self?.menu(for: $0) }
        panel.onLayout = { [weak self] in self?.updateCoveredHeight() }

    }

    func presentPanel(animated: Bool) {
        if let sheet = panelNavigationController.sheetPresentationController {
            let compact = UISheetPresentationController.Detent.custom(identifier: Self.compactDetent) { [weak self] context in
                self?.selectedSegment == nil ? min(220, context.maximumDetentValue * 0.35) : min(330, context.maximumDetentValue * 0.5)
            }
            let medium = UISheetPresentationController.Detent.medium()
            sheet.detents = [compact, medium, .large()]
            sheet.selectedDetentIdentifier = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .large : isDay ? Self.compactDetent : .medium
            sheet.largestUndimmedDetentIdentifier = .large
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
            sheet.prefersEdgeAttachedInCompactHeight = true
            sheet.delegate = self
        }
        panelNavigationController.loadViewIfNeeded()
        guard let container = panelNavigationController.view else { return }
        sheetGlass.isUserInteractionEnabled = false
        sheetGlass.translatesAutoresizingMaskIntoConstraints = false
        container.insertSubview(sheetGlass, at: 0)
        NSLayoutConstraint.activate([
            sheetGlass.topAnchor.constraint(equalTo: container.topAnchor), sheetGlass.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            sheetGlass.trailingAnchor.constraint(equalTo: container.trailingAnchor), sheetGlass.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        updatePanelBackground()
        present(panelNavigationController, animated: animated) { [weak self] in
            guard let self, !closing else { return }
            updateCoveredHeight()
            if case .day = scope { fitDay(animated: false) } else { fitMap(animated: false) }
            fitted = !data.visits.isEmpty
        }
    }

    func refreshCompactDetent() {
        guard let sheet = panelNavigationController.sheetPresentationController, sheet.selectedDetentIdentifier == Self.compactDetent else { return }
        sheet.animateChanges { sheet.invalidateDetents() }
    }

    private var isDay: Bool {
        if case .day = scope { return true }
        return false
    }

    func updateCoveredHeight() {
        guard panelNavigationController.viewIfLoaded?.window != nil, fitButtonBottom != nil else { return }
        let top = panelNavigationController.view.convert(panelNavigationController.view.bounds, to: view).minY
        let height = min(max(0, view.bounds.height - top), view.bounds.height * 0.6)
        guard abs(height - coveredHeight) > 0.5 else { return }
        coveredHeight = height
        mapView.layoutMargins = UIEdgeInsets(top: 0, left: 0, bottom: height + 12, right: 0)
        fitButtonBottom.constant = -height - 44
        view.setNeedsLayout()
    }

    func pushScope(_ scope: Scope) {
        let next = FootprintBrowserPanelController(scope: scope)
        configurePanel(next)
        if let sheet = panelNavigationController.sheetPresentationController {
            let target: UISheetPresentationController.Detent.Identifier = if case .day = scope { Self.compactDetent } else { .medium }
            if sheet.selectedDetentIdentifier != .large || target == Self.compactDetent {
                sheet.animateChanges { sheet.selectedDetentIdentifier = target }
            }
        }
        panelNavigationController.pushViewController(next, animated: true)
    }

    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        guard navigationController === panelNavigationController, let next = viewController as? FootprintBrowserPanelController, panel !== next else { return }
        panel = next
        stopReplay()
        dayTask?.cancel()
        dayRequest = UUID()
        loadedDay = nil
        dayPoints = []
        daySegments = []
        selectedSegment = nil
        fittedDay = nil
        mapView.removeOverlays(mapView.overlays.filter { !($0 is FootprintTileOverlay) })
        highlightKey = nil
        removePlaceAnnotations(mapView.annotations.compactMap { $0 as? FootprintCityAnnotation })
        setTrackEnds([])
        fitted = false
        render()
        updatePanelBackground()
        if case .day = scope { return }
        fitMap(animated: animated)
        fitted = !data.visits.isEmpty
    }

    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        guard navigationController === panelNavigationController else { return }
        updatePanelBackground()
    }

    private func updatePanelBackground() {
        let full = panelNavigationController.sheetPresentationController?.selectedDetentIdentifier == .large
        let color: UIColor = full ? .pageBackground : .clear
        sheetGlass.isHidden = full
        panelNavigationController.viewIfLoaded?.backgroundColor = color
        for controller in panelNavigationController.viewControllers { controller.viewIfLoaded?.backgroundColor = color }
    }

    func sheetPresentationControllerDidChangeSelectedDetentIdentifier(_ sheetPresentationController: UISheetPresentationController) {
        updatePanelBackground()
        updateCoveredHeight()
    }

    func close() {
        guard !closing else { return }
        closing = true
        stopReplay()
        let finish: () -> Void = { [weak self] in _ = self?.navigationController?.popViewController(animated: true) }
        if presentedViewController != nil { dismiss(animated: true, completion: finish) } else { finish() }
    }
}
