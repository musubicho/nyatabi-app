import LedgerSync
import SwiftUI
import UIKit

@MainActor @Observable
final class SocketOverlayModel {
    var expanded = false
    var trailing = true
    var top: CGFloat = 56
    var pillFrame = CGRect.zero
    var panelFrame = CGRect.zero
    var hitFrame: CGRect { expanded ? panelFrame : pillFrame }
}

@MainActor
final class SocketOverlay {
    static let shared = SocketOverlay()
    static let key = "developer.socketOverlay"

    private let model = SocketOverlayModel()
    private var window: SocketOverlayWindow?

    static var isOn: Bool { DeveloperMode.isEnabled && UserDefaults.standard.bool(forKey: key) }

    func update() {
        guard Self.isOn, let scene = UIApplication.shared.connectedScenes.lazy.compactMap({ $0 as? UIWindowScene }).first else {
            window?.isHidden = true
            window = nil
            model.expanded = false
            return
        }
        guard window?.windowScene !== scene else { return }
        let window = SocketOverlayWindow(windowScene: scene)
        window.windowLevel = .normal + 1
        window.backgroundColor = .clear
        window.model = model
        let controller = UIHostingController(rootView: SocketOverlayView(model: model, feed: SyncInspector.shared.feed) { [weak self] in self?.openInspector() })
        controller.view.backgroundColor = .clear
        window.rootViewController = controller
        window.isHidden = false
        self.window = window
    }

    private func openInspector() {
        model.expanded = false
        let window = UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard var top = window?.rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }
        let inspector = SyncInspectorViewController()
        let navigation = NavigationController(rootViewController: inspector)
        inspector.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak navigation] _ in
            navigation?.dismiss(animated: true)
        })
        top.present(navigation, animated: true)
    }
}

final class SocketOverlayWindow: UIWindow {
    weak var model: SocketOverlayModel?

    // A touch would otherwise make this window key, and the app reads its current screen and presents from the key window.
    override var canBecomeKey: Bool { false }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let model, model.hitFrame.contains(point) else { return nil }
        return super.hitTest(point, with: event)
    }
}

private struct SocketOverlayView: View {
    @Bindable var model: SocketOverlayModel
    let feed: SyncInspectorFeed
    let onOpen: () -> Void
    @State private var bounds = CGRect.zero
    @State private var drag = CGSize.zero

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let screen = SyncInspection.currentScreen() ?? ""
            let entries = feed.entries.filter { $0.screen == screen && $0.type != "ping" }
            ZStack(alignment: .bottom) {
                Color.clear
                if model.expanded {
                    SocketOverlayPanel(screen: screen, entries: entries, feed: feed, onClose: { model.expanded = false }, onOpen: onOpen)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.panelFrame = $0 }
                        .padding(.horizontal, Spacing.s)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    pill(entries)
                        .offset(drag)
                        .padding(.horizontal, Spacing.m)
                        .padding(.top, model.top)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: model.trailing ? .topTrailing : .topLeading)
                }
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { bounds = $0 }
        .animation(.spring(duration: 0.35), value: model.expanded)
    }

    private func pill(_ entries: [SyncInspector.Entry]) -> some View {
        SocketOverlayPill(status: feed.status, entries: entries)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.pillFrame = $0 }
            .onTapGesture { model.expanded = true }
            .gesture(dragging)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.expanded = true }
    }

    private var dragging: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { drag = $0.translation }
            .onEnded { _ in
                let frame = model.pillFrame
                withAnimation(.spring(duration: 0.4, bounce: 0.25)) {
                    model.trailing = frame.midX > bounds.midX
                    model.top = min(max(frame.minY - bounds.minY, 0), bounds.height - frame.height)
                    drag = .zero
                }
            }
    }
}
