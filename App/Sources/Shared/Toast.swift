import SwiftUI
import UIKit

@MainActor
enum Toast {
    enum Style {
        case plain, success, failure
    }

    static func show(_ message: String, detail: String? = nil, style: Style = .plain, undo: (() throws -> Void)? = nil) {
        let action = undo.map { handler in ToastModel.Action(title: String(localized: "Undo")) { try? handler() } }
        center.present(ToastModel.Item(message: message, detail: detail, style: style, action: action))
    }

    private static let center = ToastCenter()
}

@MainActor @Observable
final class ToastModel {
    struct Action {
        let title: String
        let run: () -> Void
    }

    struct Item: Identifiable {
        let id = UUID()
        let message: String
        let detail: String?
        let style: Toast.Style
        let action: Action?

        var duration: Duration {
            if action != nil { return .seconds(8) }
            return style == .failure || detail != nil ? .seconds(4) : .milliseconds(2500)
        }
    }

    var item: Item?
    var island: CGRect?
    var anchor = CGPoint.zero
    var maxWidth: CGFloat = 320
    var contentSize = CGSize.zero
    var dropProgress: CGFloat = 0
    var dropOpacity: Double = 0
    var bodyVisible = false
    var expanded = false
    var ink: Double = 1
    var contentVisible = false

    var collapsedSize: CGSize { island?.size ?? CGSize(width: 126, height: 37) }

    var center: CGPoint { CGPoint(x: anchor.x, y: anchor.y + contentSize.height / 2) }

    var bodyCenter: CGPoint {
        guard let island else { return center }
        return CGPoint(x: center.x, y: island.midY + (center.y - island.midY) * dropProgress)
    }

    var hitFrame: CGRect {
        guard item != nil, expanded else { return .null }
        let width = min(contentSize.width, maxWidth)
        return CGRect(x: anchor.x - width / 2, y: anchor.y, width: width, height: contentSize.height)
    }
}

@MainActor
final class ToastCenter {
    private let model = ToastModel()
    private var window: PassthroughWindow?
    private var task: Task<Void, Never>?

    func present(_ item: ToastModel.Item) {
        task?.cancel()
        task = Task {
            if model.item != nil { await hide() }
            guard !Task.isCancelled, layout() else { return }
            model.item = item
            model.bodyVisible = false
            model.expanded = false
            model.ink = 1
            model.contentVisible = false
            model.dropProgress = 0
            model.dropOpacity = 0
            window?.isHidden = false
            render()
            announce(item)
            await reveal()
            try? await Task.sleep(for: item.duration)
            guard !Task.isCancelled else { return }
            await dismissNow()
        }
    }

    func dismiss() {
        task?.cancel()
        task = Task { await dismissNow() }
    }

    private func dismissNow() async {
        await hide()
        model.item = nil
        window?.isHidden = true
    }

    private func layout() -> Bool {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
              let host = scene.windows.first(where: \.isKeyWindow) ?? scene.windows.first else { return false }
        if window?.windowScene !== scene {
            let window = PassthroughWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            window.backgroundColor = .clear
            window.model = model
            let controller = UIHostingController(rootView: ToastOverlay(model: model, onAction: { [weak self] in self?.runAction() }, onDismiss: { [weak self] in self?.dismiss() }))
            controller.view.backgroundColor = .clear
            window.rootViewController = controller
            self.window = window
        }
        let bounds = host.bounds
        let top = host.safeAreaInsets.top
        model.maxWidth = bounds.width - 32
        // No public API reports the Dynamic Island width, and it shrinks each generation (126 pt on 14–17 Pro, 95 pt on 18 Pro). Only its height and center are stable, so the toast drops from and merges into a 37 pt disc at the center; the cutout hides that disc on every island width.
        if UIDevice.current.userInterfaceIdiom == .phone, bounds.height > bounds.width, top >= 59 {
            let island = CGRect(x: bounds.midX - 18.5, y: top - 48, width: 37, height: 37)
            model.island = island
            model.anchor = CGPoint(x: bounds.midX, y: island.maxY + 10)
        } else {
            model.island = nil
            model.anchor = CGPoint(x: bounds.midX, y: top + 8)
        }
        return true
    }

    private func reveal() async {
        if UIAccessibility.isReduceMotionEnabled || model.island == nil {
            model.bodyVisible = true
            render()
            await animate(.easeOut(duration: 0.22)) {
                model.expanded = true
                model.ink = 0
                model.contentVisible = true
            }
            return
        }
        model.bodyVisible = true
        model.dropOpacity = 1
        render()
        withAnimation(.timingCurve(0.3, 0.8, 0.4, 1, duration: 0.3)) { model.dropProgress = 1 }
        withAnimation(.easeOut(duration: 0.26).delay(0.08)) {
            model.ink = 0
            model.dropOpacity = 0
        }
        withAnimation(.smooth(duration: 0.24).delay(0.2)) { model.contentVisible = true }
        await animate(.spring(response: 0.42, dampingFraction: 0.78).delay(0.06)) { model.expanded = true }
    }

    private func hide() async {
        guard model.bodyVisible else { return }
        if UIAccessibility.isReduceMotionEnabled || model.island == nil {
            await animate(.easeIn(duration: 0.2)) {
                model.expanded = false
                model.ink = 1
                model.contentVisible = false
            }
            model.bodyVisible = false
            return
        }
        // Mirrors reveal() played backwards over its 0.48 s: each step runs at 0.48 - end ..< 0.48 - start with its curve reversed.
        withAnimation(.smooth(duration: 0.24).delay(0.04)) { model.contentVisible = false }
        withAnimation(.timingCurve(0.7, 0, 0.8, 0.1, duration: 0.42)) { model.expanded = false }
        withAnimation(.easeIn(duration: 0.26).delay(0.14)) {
            model.ink = 1
            model.dropOpacity = 1
        }
        await animate(.timingCurve(0.6, 0, 0.7, 0.2, duration: 0.3).delay(0.18)) { model.dropProgress = 0 }
        model.bodyVisible = false
        model.dropOpacity = 0
    }

    // SwiftUI only animates from a state it has drawn; draw the start state before animating away from it.
    private func render() {
        guard let view = window?.rootViewController?.view else { return }
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    private func runAction() {
        model.item?.action?.run()
        dismiss()
    }

    private func announce(_ item: ToastModel.Item) {
        switch item.style {
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .failure: UINotificationFeedbackGenerator().notificationOccurred(.error)
        case .plain: break
        }
        UIAccessibility.post(notification: .announcement, argument: [item.message, item.detail].compactMap { $0 }.joined(separator: "\n"))
    }

    private func animate(_ animation: Animation, _ body: () -> Void) async {
        await withCheckedContinuation { continuation in
            withAnimation(animation, completionCriteria: .logicallyComplete, body) { continuation.resume() }
        }
    }
}

final class PassthroughWindow: UIWindow {
    weak var model: ToastModel?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let model, model.hitFrame.contains(point) else { return nil }
        return super.hitTest(point, with: event)
    }
}

private struct ToastOverlay: View {
    let model: ToastModel
    let onAction: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let island = model.island {
                IslandDrop(island: island, targetY: model.center.y, progress: model.dropProgress)
                    .opacity(model.dropOpacity)
            }
            if let item = model.item {
                ToastBody(item: item, model: model, onAction: onAction)
                    .position(model.bodyCenter)
                    .opacity(model.bodyVisible ? 1 : 0)
                    .gesture(DragGesture(minimumDistance: 8).onEnded { value in
                        if value.translation.height < -12 { onDismiss() }
                    })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }
}

private struct ToastBody: View {
    let item: ToastModel.Item
    let model: ToastModel
    let onAction: () -> Void

    var body: some View {
        let size = model.expanded ? CGSize(width: min(model.contentSize.width, model.maxWidth), height: model.contentSize.height) : model.collapsedSize
        let shape = RoundedRectangle(cornerRadius: min(size.height / 2, 26), style: .continuous)
        ZStack {
            shape.fill(.black.opacity(model.ink))
            content
                .opacity(model.contentVisible ? 1 : 0)
                .blur(radius: model.contentVisible ? 0 : 6)
                .scaleEffect(model.contentVisible ? 1 : 0.96)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .glassEffect(.regular, in: shape)
        .opacity(model.island == nil && !model.expanded ? 0 : 1)
        .background {
            content.fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { model.contentSize = $0 }
                .frame(width: model.maxWidth)
                .hidden()
        }
        .accessibilityElement(children: .combine)
    }

    private var content: some View {
        HStack(spacing: 11) {
            switch item.style {
            case .success:
                Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(Color.matcha)
            case .failure:
                Image(systemName: "exclamationmark.circle.fill").font(.title2).foregroundStyle(.red)
            case .plain:
                EmptyView()
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.message).font(.subheadline.weight(.semibold))
                if let detail = item.detail {
                    Text(detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let action = item.action {
                Button(action.title, systemImage: "arrow.uturn.backward", action: onAction)
                    .labelStyle(.titleAndIcon)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .buttonStyle(.borderless)
                    .font(.subheadline.weight(.semibold))
            }
        }
        .padding(.vertical, 10)
        .padding(.leading, item.style == .plain ? 20 : 10)
        .padding(.trailing, 20)
    }
}

private struct IslandDrop: View, Animatable {
    let island: CGRect
    let targetY: CGFloat
    var progress: CGFloat

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, _ in
            context.addFilter(.alphaThreshold(min: 0.5, color: .black))
            context.addFilter(.blur(radius: 6))
            context.drawLayer { layer in
                layer.fill(Capsule().path(in: island), with: .color(.black))
                let pinch = sin(progress * .pi) * 0.14
                let drop = island
                    .offsetBy(dx: 0, dy: (targetY - island.midY) * progress)
                    .insetBy(dx: island.width * pinch / 2, dy: -island.height * pinch / 4)
                layer.fill(Capsule().path(in: drop), with: .color(.black))
            }
        }
        .allowsHitTesting(false)
    }
}
