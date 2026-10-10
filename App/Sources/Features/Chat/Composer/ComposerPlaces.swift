import AppDiagnostics
import LedgerDomain
import LedgerPersistence
import MapKit
import SwiftUI
import UIKit

@MainActor
final class ComposerPlaces: NSObject, UIDropInteractionDelegate, UIAdaptivePresentationControllerDelegate {
    private struct Import {
        let id: UUID
        let url: URL?
        let provider: NSItemProvider?
        let originalText: String?
    }

    private static let linkAttribute = NSAttributedString.Key("composerPlaceLink")
    private weak var composer: ChatComposerView?
    private var queue: [Import] = []
    private var active: Import?
    private var failed: [UUID: Import] = [:]
    private var task: Task<Void, Never>?
    private weak var sheet: UIViewController?
    private weak var chooser: PlaceChooserViewController?
    private var cancelSelection: (() -> Void)?
    private var returnFocus = false

    init(composer: ChatComposerView) { self.composer = composer }

    var action: UIAction {
        let full = (composer?.attachmentCount ?? 0) >= ChatComposerView.attachmentLimit
        return UIAction(title: String(localized: "Choose Places"), image: MusubiIcon.uiImage(for: "mappin.and.ellipse"), attributes: full ? .disabled : []) { [weak self] _ in
            self?.pickPlaces()
        }
    }

    private func search(_ hint: PlaceHint) async -> [Candidate] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = hint.name
        request.resultTypes = [.pointOfInterest, .address]
        if let region = chooser?.visibleRegion { request.region = region }
        let items = try? await NetworkDiagnostics.measure("maps.search", { try await MKLocalSearch(request: request).start().mapItems })
        return (items ?? []).compactMap(PlaceSearch.makeCandidate)
    }

    private func initialRegion() async -> MKCoordinateRegion? {
        if let region = await composer?.placeRegion?() { return region }
        let manager = CLLocationManager()
        guard manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways,
              let location = manager.location else { return nil }
        return MKCoordinateRegion(center: location.coordinate, latitudinalMeters: 3000, longitudinalMeters: 3000)
    }

    private func pickPlaces() {
        guard let composer, composer.isEnabled, composer.showsAttachments else { return }
        let remaining = ChatComposerView.attachmentLimit - composer.attachmentCount
        guard remaining > 0 else { return }
        let coordinate = composer.agentPlaces.last.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        let controller = PlaceChooserViewController(query: "", coordinate: coordinate, region: nil, startRegion: { [weak self] in await self?.initialRegion() },
            search: { [weak self] in await self?.search($0) ?? [] }, onSelect: { _ in }, onCancel: { [weak self] in self?.closeSheet() },
            selectionLimit: remaining, attachedPlaces: composer.agentPlaces, onFinish: { [weak self] places in
                guard let self else { return }
                closeSheet { [weak self] in
                    guard let self, let composer = self.composer else { return }
                    for place in places { composer.addAttachment(ComposerAttachment(content: .place(place))) }
                    restoreFocus()
                }
            })
        chooser = controller
        _ = presentSheet(UINavigationController(rootViewController: controller))
    }

    func open(_ id: UUID) {
        guard let composer, let attachment = composer.attachments.first(where: { $0.id == id }) else { return }
        if case .failed = attachment.content {
            guard let request = failed.removeValue(forKey: id) else { return }
            composer.replaceAttachment(ComposerAttachment(id: id, content: .resolving))
            queue.append(request)
            startNext()
            return
        }
        guard case .place(let place) = attachment.content else { return }
        show([place], editing: id)
    }

    func show(_ places: [Candidate], editing id: UUID? = nil) {
        let change: (() -> Void)? = id.flatMap { id in places.first.map { place in { [weak self] in
            self?.closeSheet { [weak self] in self?.change(id, place: place) }
        } } }
        let controller = UIHostingController(rootView: ChatPlacesDetail(places: places, onChange: change, onClose: { [weak self] in self?.closeSheet() }))
        controller.view.backgroundColor = .pageBackground
        _ = presentSheet(controller, detents: [.medium(), .large()])
    }

    private func change(_ id: UUID, place: Candidate) {
        let controller = PlaceChooserViewController(query: "", coordinate: .init(latitude: place.latitude, longitude: place.longitude), region: nil, startRegion: nil,
            search: { [weak self] in await self?.search($0) ?? [] }, onSelect: { [weak self] replacement in
                self?.closeSheet { [weak self] in
                    guard let self, let composer = self.composer else { return }
                    guard !composer.agentPlaces.contains(where: { $0.representsSamePlace(as: replacement) && !$0.representsSamePlace(as: place) }) else {
                        Toast.show(String(localized: "\(replacement.name) is already attached."))
                        restoreFocus()
                        return
                    }
                    composer.replaceAttachment(ComposerAttachment(id: id, content: .place(replacement)))
                    restoreFocus()
                }
            }, onCancel: { [weak self] in self?.closeSheet() })
        chooser = controller
        _ = presentSheet(UINavigationController(rootViewController: controller))
    }

    private func presentSheet(_ controller: UIViewController, detents: [UISheetPresentationController.Detent] = [.large()]) -> Bool {
        guard let composer, let presenter = composer.presenter, presenter.presentedViewController == nil else { return false }
        returnFocus = returnFocus || composer.input.isFirstResponder
        composer.focusInput(false)
        controller.sheetPresentationController?.detents = detents
        controller.sheetPresentationController?.prefersGrabberVisible = true
        sheet = controller
        presenter.present(controller, animated: true)
        controller.presentationController?.delegate = self
        return true
    }

    private func closeSheet(_ completion: (() -> Void)? = nil) {
        cancelSelection = nil
        guard let sheet else { if let completion { completion() } else { restoreFocus() }; return }
        sheet.dismiss(animated: true) { [weak self] in
            self?.sheet = nil
            self?.chooser = nil
            if let completion { completion() } else { self?.restoreFocus() }
        }
    }

    private func restoreFocus() {
        if returnFocus, let composer, composer.window != nil, composer.isEnabled { composer.focusInput(true) }
        returnFocus = false
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        sheet = nil
        chooser = nil
        let cancel = cancelSelection
        cancelSelection = nil
        cancel?()
        restoreFocus()
    }

    func paste(_ providers: [NSItemProvider], text: String?) -> Bool {
        guard let composer, composer.isEnabled, composer.showsAttachments else { return false }
        if let text {
            let links = AppleMapsLink.links(in: text)
            if !links.isEmpty {
                let start = composer.input.selectedRange.location
                composer.input.insertText(text)
                for link in links {
                    guard (try? AppleMapsLink.parse(link.url)) != nil else {
                        Toast.show(AppleMapsLink.Failure.unsupported.localizedDescription, style: .failure)
                        continue
                    }
                    let id = UUID()
                    guard composer.addAttachment(ComposerAttachment(id: id, content: .resolving)) else { continue }
                    let range = NSRange(location: start + link.range.location, length: link.range.length)
                    let original = (text as NSString).substring(with: link.range)
                    composer.input.textStorage.addAttribute(Self.linkAttribute, value: id.uuidString, range: range)
                    queue.append(Import(id: id, url: link.url, provider: nil, originalText: original))
                }
                startNext()
                return true
            }
        }
        let maps = providers.filter { $0.canLoadObject(ofClass: MKMapItem.self) || $0.canLoadObject(ofClass: NSURL.self) }
        guard !maps.isEmpty else { return false }
        receive(maps)
        return true
    }

    private func receive(_ providers: [NSItemProvider]) {
        guard let composer else { return }
        for provider in providers {
            let id = UUID()
            guard composer.addAttachment(ComposerAttachment(id: id, content: .resolving)) else { continue }
            queue.append(Import(id: id, url: nil, provider: provider, originalText: nil))
        }
        startNext()
    }

    private func startNext() {
        guard active == nil, !queue.isEmpty else { return }
        let request = queue.removeFirst()
        active = request
        task = Task { [weak self] in
            guard let self else { return }
            defer {
                if active?.id == request.id { active = nil; task = nil; startNext() }
            }
            do {
                let candidates: [Candidate]
                if let url = request.url { candidates = try await AppleMapsLink.resolve(url) }
                else if let provider = request.provider { candidates = try await load(provider) }
                else { throw AppleMapsLink.Failure.unavailable }
                try Task.checkCancellation()
                guard !candidates.isEmpty else { composer?.removeAttachment(request.id); return }
                let chosen = candidates.count == 1 ? candidates.first : await choose(candidates)
                try Task.checkCancellation()
                guard let chosen else { composer?.removeAttachment(request.id); return }
                complete(request, place: chosen)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, let composer, composer.attachments.contains(where: { $0.id == request.id }) else { return }
                failed[request.id] = request
                composer.replaceAttachment(ComposerAttachment(id: request.id, content: .failed))
                Toast.show(NetworkFailure.message(error), style: .failure)
            }
        }
    }

    private func load(_ provider: NSItemProvider) async throws -> [Candidate] {
        if provider.canLoadObject(ofClass: MKMapItem.self) {
            let place: Candidate? = await withCheckedContinuation { continuation in
                _ = provider.loadObject(ofClass: MKMapItem.self) { item, _ in
                    continuation.resume(returning: (item as? MKMapItem).flatMap(PlaceSearch.makeCandidate))
                }
            }
            if let place { _ = try MessageAttachments(places: [place]); return [place] }
        }
        if provider.canLoadObject(ofClass: NSURL.self) {
            let url: URL? = await withCheckedContinuation { continuation in
                _ = provider.loadObject(ofClass: NSURL.self) { value, _ in continuation.resume(returning: (value as? NSURL).map { $0 as URL }) }
            }
            if let url {
                if !AppleMapsLink.accepts(url) {
                    try Task.checkCancellation()
                    composer?.input.insertText(url.absoluteString)
                    return []
                }
                return try await AppleMapsLink.resolve(url)
            }
        }
        if provider.canLoadObject(ofClass: NSString.self) {
            let text: String? = await withCheckedContinuation { continuation in
                _ = provider.loadObject(ofClass: NSString.self) { value, _ in continuation.resume(returning: value as? String) }
            }
            if let text, let url = AppleMapsLink.links(in: text).first?.url { return try await AppleMapsLink.resolve(url) }
        }
        throw AppleMapsLink.Failure.unsupported
    }

    private func choose(_ candidates: [Candidate]) async -> Candidate? {
        await withCheckedContinuation { continuation in
            var finished = false
            let finish: (Candidate?) -> Void = { [weak self] place in
                guard !finished else { return }
                finished = true
                self?.closeSheet { continuation.resume(returning: place) }
            }
            let controller = PlaceChooserViewController(query: candidates.first?.name ?? "", coordinate: nil, region: nil, startRegion: nil,
                search: { _ in candidates }, onSelect: { finish($0) }, onCancel: { finish(nil) })
            cancelSelection = { finish(nil) }
            chooser = controller
            if !presentSheet(UINavigationController(rootViewController: controller)) {
                cancelSelection = nil
                finished = true
                continuation.resume(returning: nil)
            }
        }
    }

    private func complete(_ request: Import, place: Candidate) {
        guard let composer, composer.attachments.contains(where: { $0.id == request.id }) else { return }
        var range = markedRange(request.id)
        if let original = request.originalText {
            guard let marked = range, (composer.input.text as NSString).substring(with: marked) == original else {
                composer.removeAttachment(request.id)
                return
            }
            range = Self.absorbingOneSpace(marked, in: composer.input.text as NSString)
        }
        let duplicate = composer.attachments.first { attachment in
            if case .place(let existing) = attachment.content { existing.representsSamePlace(as: place) } else { false }
        }
        let undo = composer.input.undoManager
        undo?.beginUndoGrouping()
        if let range, let start = composer.input.position(from: composer.input.beginningOfDocument, offset: range.location),
           let end = composer.input.position(from: start, offset: range.length), let textRange = composer.input.textRange(from: start, to: end) {
            let selection = composer.input.selectedRange
            composer.input.replace(textRange, withText: "")
            let location = selection.location >= NSMaxRange(range) ? selection.location - range.length : min(selection.location, range.location)
            composer.input.selectedRange = NSRange(location: location, length: 0)
        }
        if let duplicate {
            composer.removeAttachment(request.id)
            composer.highlightAttachment(duplicate.id)
            Toast.show(String(localized: "\(place.name) is already attached."))
        } else {
            let attachment = ComposerAttachment(id: request.id, content: .place(place))
            composer.replaceAttachment(attachment)
            composer.registerAddedAttachment(attachment)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        undo?.endUndoGrouping()
        composer.textViewDidChange(composer.input)
    }

    static func absorbingOneSpace(_ range: NSRange, in text: NSString) -> NSRange {
        let end = NSMaxRange(range)
        func isSpace(_ index: Int) -> Bool { index >= 0 && index < text.length && text.character(at: index) == 0x20 }
        func isBoundary(_ index: Int) -> Bool {
            guard index >= 0, index < text.length else { return true }
            let scalar = Unicode.Scalar(text.character(at: index)).map(Character.init)
            return scalar.map { $0.isWhitespace || $0.isPunctuation } ?? false
        }
        if isSpace(end), isBoundary(range.location - 1) { return NSRange(location: range.location, length: range.length + 1) }
        if isSpace(range.location - 1), isBoundary(end) { return NSRange(location: range.location - 1, length: range.length + 1) }
        return range
    }

    private func markedRange(_ id: UUID) -> NSRange? {
        guard let text = composer?.input.textStorage else { return nil }
        var result: NSRange?
        text.enumerateAttribute(Self.linkAttribute, in: NSRange(location: 0, length: text.length)) { value, range, stop in
            if value as? String == id.uuidString { result = range; stop.pointee = true }
        }
        return result
    }

    func cancel(_ id: UUID) {
        queue.removeAll { $0.id == id }
        failed[id] = nil
        if let range = markedRange(id) { composer?.input.textStorage.removeAttribute(Self.linkAttribute, range: range) }
        guard active?.id == id else { return }
        task?.cancel()
        cancelSelection?()
        active = nil
        task = nil
        startNext()
    }

    func cancelAll() {
        queue = []
        failed = [:]
        task?.cancel()
        cancelSelection?()
        active = nil
        task = nil
    }

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        composer?.isEnabled == true && composer?.showsAttachments == true
            && (session.canLoadObjects(ofClass: MKMapItem.self) || session.canLoadObjects(ofClass: NSURL.self))
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnter session: UIDropSession) { composer?.showPlaceDropTarget(true) }
    func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) { composer?.showPlaceDropTarget(false) }
    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: UIDropSession) { composer?.showPlaceDropTarget(false) }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        UIDropProposal(operation: (composer?.attachmentCount ?? 0) < ChatComposerView.attachmentLimit ? .copy : .cancel)
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        composer?.showPlaceDropTarget(false)
        receive(session.items.map(\.itemProvider))
    }
}
