import SwiftUI
import UIKit

final class DebugDropletTuner: UIViewController {
    private let composer = ChatComposerView()
    private var itemCount = 2

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Droplet Menu"
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = .pageBackground

        let panel = UIHostingController(rootView: DropletTunerPanel(
            onItemCount: { [weak self] in self?.itemCount = $0 },
            onSpeed: { [weak self] in self?.view.window?.layer.speed = Float($0) }
        ))
        addChild(panel)
        panel.view.backgroundColor = .clear
        view.addSubview(panel.view)
        panel.didMove(toParent: self)

        composer.attachmentActions = { [weak self] in
            let actions = [
                UIAction(title: String(localized: "Take Photo"), image: UIImage(systemName: "camera")) { _ in },
                UIAction(title: String(localized: "Photo Library"), image: UIImage(systemName: "photo.on.rectangle")) { _ in },
                UIAction(title: String(localized: "Chat History"), image: UIImage(systemName: "bubble.left.and.bubble.right")) { _ in },
            ]
            return Array(actions.prefix(self?.itemCount ?? 2))
        }
        view.addSubview(composer)

        for subview in [panel.view!, composer] { subview.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            panel.view.topAnchor.constraint(equalTo: view.topAnchor),
            panel.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            panel.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panel.view.bottomAnchor.constraint(equalTo: composer.topAnchor),
            composer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            composer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            composer.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        view.window?.layer.speed = 1
    }
}

private struct DropletTunerPanel: View {
    var onItemCount: (Int) -> Void
    var onSpeed: (Double) -> Void

    @State private var tuning = DropletMenu.tuning
    @State private var itemCount = 2
    @State private var speed = 1.0
    @State private var copied = false

    var body: some View {
        Form {
            Section {
                Picker(selection: $itemCount) {
                    Text(verbatim: "2 (composer)").tag(2)
                    Text(verbatim: "3 (ledger)").tag(3)
                } label: {
                    Text(verbatim: "Items")
                }
                slider("Animation speed", $speed, 0.1...1, step: 0.05) { "×\(String(format: "%.2f", $0))" }
                Text(verbatim: "Settles at \(ms(tuning.settleTime)) · labels at \(ms(max(0, tuning.settleTime + tuning.labelOffset)))")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            } header: {
                Text(verbatim: "Playback · tap + below")
            }
            Section {
                slider("Duration", $tuning.flightDuration, 0.2...0.9, step: 0.01, format: ms)
                slider("Bounce", $tuning.flightBounce, 0...0.8, step: 0.01, format: decimal)
            } header: {
                Text(verbatim: "Flight spring")
            }
            Section {
                slider("Start scale", $tuning.startScale, 0.1...1, step: 0.05, format: percent)
                slider("Size duration", $tuning.sizeDuration, 0.15...1, step: 0.01, format: ms)
                slider("Size bounce", $tuning.sizeBounce, 0...0.7, step: 0.01, format: decimal)
                slider("Icon delay", $tuning.iconDelay, 0...0.5, step: 0.01, format: ms)
            } header: {
                Text(verbatim: "Grow from small")
            }
            Section {
                Toggle(isOn: $tuning.stretch) { Text(verbatim: "Stretch keyframes") }
                Toggle(isOn: $tuning.pressSquash) { Text(verbatim: "Squash + on press") }
                slider("Shrink + on throw", $tuning.baseShrink, 0...0.3, step: 0.01, format: percent)
            } header: {
                Text(verbatim: "Deformation")
            }
            Section {
                slider("Gap", $tuning.gap, 8...48, step: 1, format: points)
                slider("Flight spacing", $tuning.flightSpacing, 0...60, step: 1, format: points)
                slider("Hold", $tuning.spacingHold, 0...0.8, step: 0.01, format: ms)
                slider("Relax", $tuning.spacingRelax, 0.05...1, step: 0.01, format: ms)
                slider("Resting spacing", $tuning.restingSpacing, 0...24, step: 1, format: points)
            } header: {
                Text(verbatim: "Glass merging")
            }
            Section {
                slider("Offset from settle", $tuning.labelOffset, -0.4...0.2, step: 0.01, format: ms)
                slider("Shift", $tuning.labelShift, 0...32, step: 1, format: points)
                slider("Duration", $tuning.labelDuration, 0.1...0.6, step: 0.01, format: ms)
                slider("Scrim", $tuning.scrimAlpha, 0...1, step: 0.05, format: percent)
            } header: {
                Text(verbatim: "Labels and scrim")
            }
            Section {
                Button { UIPasteboard.general.string = swiftText; copied = true } label: { Text(verbatim: copied ? "Copied" : "Copy values") }
                Button(role: .destructive) { tuning = DropletMenu.Tuning() } label: { Text(verbatim: "Reset to defaults") }
            }
        }
        .settingsStyle()
        .onChange(of: tuning) { _, value in
            DropletMenu.tuning = value
            copied = false
        }
        .onChange(of: itemCount) { _, value in onItemCount(value) }
        .onChange(of: speed) { _, value in onSpeed(value) }
    }

    private var swiftText: String {
        Mirror(reflecting: tuning).children.compactMap { child in child.label.map { "\($0): \(child.value)" } }.joined(separator: "\n")
    }

    private func slider<V: BinaryFloatingPoint>(_ title: String, _ value: Binding<V>, _ range: ClosedRange<V>, step: V.Stride,
                                                format: @escaping (Double) -> String) -> some View where V.Stride: BinaryFloatingPoint {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: title)
                Spacer()
                Text(verbatim: format(Double(value.wrappedValue))).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step)
        }
    }

    private func ms(_ value: Double) -> String { "\(Int((value * 1000).rounded())) ms" }
    private func decimal(_ value: Double) -> String { String(format: "%.2f", value) }
    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }
    private func points(_ value: Double) -> String { "\(Int(value.rounded())) pt" }
}
