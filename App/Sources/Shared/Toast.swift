import SwiftUI
import UIKit

@MainActor
enum Toast {
    enum Style {
        case plain, success, failure
    }

    struct Merge {
        let key: String
        let label: String
        let message: @Sendable (Int) -> String

        static func deletedExpense(_ merchant: String) -> Merge {
            Merge(key: "deletedExpenses", label: merchant) { String(localized: "Deleted \($0) expenses") }
        }
    }

    static func show(_ message: String, detail: String? = nil, style: Style = .plain, merge: Merge? = nil, undo: (() throws -> Void)? = nil) {
        let action = undo.map { handler in ToastModel.Action(title: String(localized: "Undo")) { try? handler() } }
        center.present(ToastModel.Item(message: message, detail: detail, style: style, action: action, merge: merge, labels: merge.map { [$0.label] } ?? []))
    }

    static func show(_ message: String, detail: String? = nil, style: Style = .plain, action title: String, icon: String = "arrow.uturn.backward",
                     perform: @escaping () -> Void) {
        center.present(ToastModel.Item(message: message, detail: detail, style: style, action: ToastModel.Action(title: title, icon: icon, run: perform), merge: nil))
    }

    static func clear() { center.clear() }

    static let center = ToastCenter()
}

@MainActor @Observable
final class ToastModel {
    struct Action {
        let title: String
        var icon = "arrow.uturn.backward"
        let run: () -> Void
    }

    struct Item: Identifiable {
        let id = UUID()
        var message: String
        var detail: String?
        let style: Toast.Style
        var action: Action?
        let merge: Toast.Merge?
        var labels: [String] = []
        var size = CGSize.zero
        var revealed = false
        var ink: Double = 1
        var contentVisible = false
        var notice: Toast.Notice?

        var duration: Duration {
            if notice != nil { return .seconds(4) }
            if action != nil { return .seconds(8) }
            return style == .failure || detail != nil ? .seconds(4) : .milliseconds(2500)
        }
    }

    static let depthLimit = 3
    static let peek: CGFloat = 10

    var items: [Item] = []
    var dropping: UUID?
    var listOpen = false
    var island: CGRect?
    var ink = Color.black
    var anchor = CGPoint.zero
    var maxWidth: CGFloat = 320
    var dropProgress: CGFloat = 0
    var dropOpacity: Double = 0

    var collapsedSize: CGSize { island?.size ?? CGSize(width: 126, height: 37) }

    var dropTargetY: CGFloat { anchor.y + (items.first.map { fitted($0.size).height } ?? 0) / 2 }

    var hitFrame: CGRect {
        if listOpen { return .infinite }
        guard let front = items.first, front.revealed else { return .null }
        let size = fitted(front.size)
        return CGRect(x: anchor.x - size.width / 2, y: anchor.y, width: size.width, height: size.height + CGFloat(items.count - 1) * Self.peek)
    }

    func update(_ id: UUID, _ change: (inout Item) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }

    func size(of item: Item, at index: Int) -> CGSize {
        item.revealed ? slot(of: item, at: index) : collapsedSize
    }

    func center(of item: Item, at index: Int) -> CGPoint {
        let top = listOpen
            ? anchor.y + items.prefix(index).reduce(CGFloat(0)) { $0 + fitted($1.size).height + 8 }
            : anchor.y + CGFloat(index) * Self.peek
        let y = top + slot(of: item, at: index).height / 2
        guard let island, item.id == dropping else { return CGPoint(x: anchor.x, y: y) }
        return CGPoint(x: anchor.x, y: island.midY + (y - island.midY) * dropProgress)
    }

    private func slot(of item: Item, at index: Int) -> CGSize {
        fitted(listOpen || index == 0 ? item.size : (items.first ?? item).size)
    }

    private func fitted(_ size: CGSize) -> CGSize {
        CGSize(width: min(size.width, maxWidth), height: size.height)
    }
}

@MainActor
final class ToastCenter {
    private let model = ToastModel()
    private var window: PassthroughWindow?
    private var timers: [UUID: Task<Void, Never>] = [:]

    func clear() {
        timers.values.forEach { $0.cancel() }
        timers.removeAll()
        model.items.removeAll()
        model.listOpen = false
        window?.isHidden = true
    }

    func present(_ item: ToastModel.Item) {
        guard layout() else { return }
        if let notice = item.notice, var front = model.items.first, let shown = front.notice, shown.key == notice.key {
            let merged = shown.merged(with: notice)
            front.notice = merged
            front.message = merged.title
            front.detail = merged.text
            withAnimation(.snappy) { model.items[0] = front }
            announce(front)
            schedule(front.id)
            return
        }
        if let merge = item.merge, var front = model.items.first, front.merge?.key == merge.key,
           let previous = front.action, let latest = item.action {
            front.labels.append(merge.label)
            front.message = merge.message(front.labels.count)
            front.detail = front.labels.formatted(.list(type: .and))
            front.action = ToastModel.Action(title: latest.title) {
                latest.run()
                previous.run()
            }
            withAnimation(.snappy) { model.items[0] = front }
            announce(front)
            schedule(front.id)
            return
        }
        window?.isHidden = false
        withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
            model.dropProgress = 0
            model.dropOpacity = 0
            model.dropping = item.id
            model.items.insert(item, at: 0)
            while model.items.count > ToastModel.depthLimit {
                timers.removeValue(forKey: model.items.removeLast().id)?.cancel()
            }
        }
        render()
        announce(item)
        Task {
            await reveal(item.id)
            schedule(item.id)
        }
    }

    func dismiss(_ id: UUID) {
        timers.removeValue(forKey: id)?.cancel()
        Task {
            await animate(.smooth(duration: 0.3)) {
                model.items.removeAll { $0.id == id }
                if model.items.isEmpty { model.listOpen = false }
            }
            if model.items.isEmpty { window?.isHidden = true }
        }
    }

    func updateNotice(key: String, _ change: (inout Toast.Notice) -> Void) {
        guard let index = model.items.firstIndex(where: { $0.notice?.key == key }), var notice = model.items[index].notice else { return }
        change(&notice)
        withAnimation(.snappy) { model.items[index].notice = notice }
    }

    func tap(_ id: UUID) {
        guard let notice = model.items.first(where: { $0.id == id })?.notice else { return setList(open: true) }
        setList(open: false)
        dismiss(id)
        notice.open()
    }

    func hold(_ id: UUID, _ holding: Bool) {
        guard !model.listOpen else { return }
        if holding { timers.removeValue(forKey: id)?.cancel() } else { schedule(id) }
    }

    func setList(open: Bool) {
        guard open != model.listOpen, !open || model.items.count > 1 else { return }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { model.listOpen = open }
        if open {
            timers.values.forEach { $0.cancel() }
            timers.removeAll()
        } else {
            // ponytail: collapsing restarts each toast's full duration; track remaining time if that feels too long.
            model.items.forEach { schedule($0.id) }
        }
    }

    private func schedule(_ id: UUID) {
        timers.removeValue(forKey: id)?.cancel()
        guard !model.listOpen, let item = model.items.first(where: { $0.id == id }) else { return }
        timers[id] = Task { [weak self] in
            try? await Task.sleep(for: item.duration)
            guard !Task.isCancelled else { return }
            self?.dismiss(id)
        }
    }

    private func layout() -> Bool {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
              let host = scene.windows.first(where: \.isKeyWindow) ?? scene.windows.first else { return false }
        if window?.windowScene !== scene {
            let window = PassthroughWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            window.backgroundColor = .clear
            window.model = model
            let overlay = ToastOverlay(
                model: model,
                onAction: { [weak self] id in self?.runAction(id) },
                onDismiss: { [weak self] id in self?.dismiss(id) },
                onList: { [weak self] open in self?.setList(open: open) },
                onTap: { [weak self] id in self?.tap(id) },
                onHold: { [weak self] id, holding in self?.hold(id, holding) }
            )
            let controller = UIHostingController(rootView: overlay)
            controller.view.backgroundColor = .clear
            window.rootViewController = controller
            self.window = window
        }
        let bounds = host.bounds
        let top = host.safeAreaInsets.top
        // No public API reports the Dynamic Island width, and it shrinks each generation (126 pt on 14–17 Pro, 95 pt on 18 Pro). Only its height and center are stable, so the toast drops from a 37 pt disc at the center; the cutout hides that disc on every island width.
        if UIDevice.current.userInterfaceIdiom == .phone, bounds.height > bounds.width, top >= 59 {
            let island = CGRect(x: bounds.midX - 18.5, y: top - 48, width: 37, height: 37)
            model.maxWidth = bounds.width - 32
            model.island = island
            model.ink = .black
            model.anchor = CGPoint(x: bounds.midX, y: island.maxY + 10)
        } else {
            let insets = host.safeAreaInsets
            let content = bounds.inset(by: UIEdgeInsets(top: 0, left: insets.left, bottom: 0, right: insets.right))
            let touch = scene.windows.lazy.compactMap { ($0 as? TouchTrackingWindow)?.lastTouch }.first
            let page = ToastPlacement.page(content: content, fold: SpreadArrangement.fold(in: host), touchX: touch?.x)
            model.maxWidth = page.width - 32
            // Without an island the screen edge stands in for it: the disc waits just above the edge, so only the drop shows, in the page's own surface color.
            model.island = CGRect(x: page.midX - 18.5, y: -37, width: 37, height: 37)
            model.ink = .cardBackground
            model.anchor = CGPoint(x: page.midX, y: top + 8)
        }
        return true
    }

    private func reveal(_ id: UUID) async {
        if UIAccessibility.isReduceMotionEnabled || model.island == nil {
            await animate(.easeOut(duration: 0.22)) {
                model.update(id) {
                    $0.revealed = true
                    $0.ink = 0
                    $0.contentVisible = true
                }
            }
            return
        }
        model.dropOpacity = 1
        render()
        withAnimation(.timingCurve(0.3, 0.8, 0.4, 1, duration: 0.3)) { model.dropProgress = 1 }
        withAnimation(.easeOut(duration: 0.26).delay(0.08)) {
            model.update(id) { $0.ink = 0 }
            model.dropOpacity = 0
        }
        withAnimation(.smooth(duration: 0.24).delay(0.2)) { model.update(id) { $0.contentVisible = true } }
        await animate(.spring(response: 0.42, dampingFraction: 0.78).delay(0.06)) { model.update(id) { $0.revealed = true } }
    }

    // SwiftUI only animates from a state it has drawn; draw the start state before animating away from it.
    private func render() {
        guard let view = window?.rootViewController?.view else { return }
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    private func runAction(_ id: UUID) {
        model.items.first(where: { $0.id == id })?.action?.run()
        dismiss(id)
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
    let onAction: (UUID) -> Void
    let onDismiss: (UUID) -> Void
    let onList: (Bool) -> Void
    let onTap: (UUID) -> Void
    let onHold: (UUID, Bool) -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .topLeading) {
            if model.listOpen {
                Color.black.opacity(colorScheme == .dark ? 0.3 : 0.12)
                    .contentShape(Rectangle())
                    .onTapGesture { onList(false) }
                    .transition(.opacity)
            }
            if let island = model.island {
                IslandDrop(island: island, targetY: model.dropTargetY, progress: model.dropProgress, ink: model.ink)
                    .shadow(color: .black.opacity(model.ink == .black ? 0 : 0.12), radius: 8, y: 3)
                    .opacity(model.dropOpacity)
            }
            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                ToastBody(item: item, index: index, model: model) { onAction(item.id) }
                    .position(model.center(of: item, at: index))
                    .zIndex(Double(ToastModel.depthLimit - index))
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
                    .onTapGesture { onTap(item.id) }
                    .simultaneousGesture(DragGesture(minimumDistance: 0)
                        .onChanged { _ in onHold(item.id, true) }
                        .onEnded { _ in onHold(item.id, false) })
                    .gesture(DragGesture(minimumDistance: 8).onEnded { value in
                        if value.translation.height < -12 { onDismiss(item.id) }
                    })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }
}

private struct ToastBody: View {
    let item: ToastModel.Item
    let index: Int
    let model: ToastModel
    let onAction: () -> Void

    var body: some View {
        let size = model.size(of: item, at: index)
        let shape = RoundedRectangle(cornerRadius: min(size.height / 2, 26), style: .continuous)
        let front = index == 0 || model.listOpen
        let showsContent = item.contentVisible && front
        ZStack {
            shape.fill(model.ink.opacity(item.ink))
            content
                .opacity(showsContent ? 1 : 0)
                .blur(radius: showsContent ? 0 : 6)
                .scaleEffect(showsContent ? 1 : 0.96)
                .allowsHitTesting(showsContent)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .glassEffect(.regular, in: shape)
        .scaleEffect(front ? 1 : 1 - 0.06 * CGFloat(index))
        .opacity(model.island == nil && !item.revealed ? 0 : 1)
        .background {
            content.fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                    withAnimation(.snappy) { model.update(item.id) { $0.size = size } }
                }
                .frame(width: model.maxWidth)
                .hidden()
        }
        .accessibilityElement(children: .combine)
        .accessibilityHidden(!front)
    }

    @ViewBuilder private var content: some View {
        if let notice = item.notice {
            NoticeContent(notice: notice)
        } else {
            plainContent
        }
    }

    private var plainContent: some View {
        HStack(spacing: 11) {
            switch item.style {
            case .success:
                Image(decorative: "musubi-done").resizable().frame(width: 28, height: 28)
            case .failure:
                Image(decorative: "musubi-failed").resizable().frame(width: 28, height: 28)
            case .plain:
                EmptyView()
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.message).font(.subheadline.weight(.semibold)).contentTransition(.numericText())
                if let detail = item.detail {
                    Text(detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let action = item.action {
                Button(action: onAction) { Label(action.title, musubi: action.icon, size: 18) }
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
    let ink: Color

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, _ in
            context.addFilter(.alphaThreshold(min: 0.5, color: ink))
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

enum ToastPlacement {
    static func page(content: CGRect, fold: CGRect?, touchX: CGFloat?) -> CGRect {
        guard let fold, fold.height > fold.width, fold.minX > content.minX, fold.maxX < content.maxX else { return content }
        var page = content
        if let touchX, touchX < fold.midX {
            page.size.width = fold.minX - content.minX
        } else {
            page.origin.x = fold.maxX
            page.size.width = content.maxX - fold.maxX
        }
        return page
    }
}
