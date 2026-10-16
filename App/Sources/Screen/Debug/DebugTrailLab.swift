import LedgerDomain
import SwiftUI
import UIKit

enum TrailExportAccess: String, CaseIterable {
    case account, pro, free

    @MainActor var allows: Bool {
        switch self {
        case .account: BillingModel.shared.isPro
        case .pro: true
        case .free: false
        }
    }
}

struct TrailProScope<Content: View>: View {
    @ViewBuilder var content: Content
    @AppStorage("debug.trail.exportAccess") private var access = TrailExportAccess.account

    var body: some View {
        content.environment(\.trailPro, access.allows)
    }
}

struct TrailExportRequest: Identifiable {
    let id = UUID()
    var days: Set<String>?
}

private struct TrailExportGate: ViewModifier {
    let trip: TrailTrip
    @Binding var request: TrailExportRequest?
    @State private var pending: TrailExportRequest?
    @State private var paywall: TrailExportRequest?
    @AppStorage("debug.trail.exportAccess") private var access = TrailExportAccess.account

    func body(content: Content) -> some View {
        content
            .onChange(of: request?.id) {
                guard let request, !access.allows else { return }
                paywall = request
                self.request = nil
            }
            .sheet(item: Binding(get: { access.allows ? request : nil }, set: { request = $0 })) { request in
                TrailExportSheet(trip: trip, days: request.days)
            }
            .sheet(item: $paywall, onDismiss: {
                if let pending { request = pending }
                pending = nil
            }) { gated in
                PaywallSheet(context: .trackExport) { pending = gated }
            }
    }
}

extension View {
    func trailExportGate(trip: TrailTrip, request: Binding<TrailExportRequest?>) -> some View {
        modifier(TrailExportGate(trip: trip, request: request))
    }
}

struct DebugTrailFinishedTrip: View {
    let trip: TrailTrip
    var onDays: () -> Void
    @State private var replaying = false
    @State private var export: TrailExportRequest?
    @AppStorage("debug.trail.exportAccess") private var access = TrailExportAccess.account

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.l) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(verbatim: "Ended · Nov 20 – 22").font(.footnote).foregroundStyle(.secondary)
                    Text(verbatim: "¥43,600").font(.system(.largeTitle, design: .rounded, weight: .semibold)).monospacedDigit()
                    Text(verbatim: "2 people · settled").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Spacing.l)
                .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text("This Trip's Footprint").font(.footnote).foregroundStyle(.secondary).padding(.horizontal, Spacing.l)
                    TripTrailCard(trip: trip, onReplay: { replaying = true }, onDays: onDays)
                }
            }
            .padding(Spacing.l)
        }
        .background(Color.pageBackground)
        .navigationTitle(trip.title)
        .fullScreenCover(isPresented: $replaying) {
            TrailReplayView(trip: trip, summary: { .kyotoSample }) { export = TrailExportRequest() }
                .trailExportGate(trip: trip, request: $export)
                .environment(\.trailPro, access.allows)
        }
        .environment(\.trailPro, access.allows)
    }
}

struct DebugTrailDays: View {
    let trip: TrailTrip
    @State private var export: TrailExportRequest?
    @AppStorage("debug.trail.exportAccess") private var access = TrailExportAccess.account

    var body: some View {
        TrailDayRecapView(trip: trip) { export = TrailExportRequest(days: $0.map { [$0] }) }
            .trailExportGate(trip: trip, request: $export)
            .environment(\.trailPro, access.allows)
    }
}

struct DebugTrailHub: View {
    var onOpen: (String) -> Void
    @AppStorage("debug.trail.exportAccess") private var access = TrailExportAccess.account
    @AppStorage("debug.trail.month") private var month = false

    var body: some View {
        Form {
            Section {
                row("trail-finished", "Finished Trip", "flag.checkered", "Start here: card, replay, by day, export")
            } header: {
                Text(verbatim: "Flow")
            }
            Section {
                row("trail-replay", "Replay", "play.circle", nil)
                row("trail-days", "By Day", "list.bullet.rectangle", nil)
                row("trail-export", "Export Sheet", "square.and.arrow.up", "Skips the Pro check")
                row("trail-recap", "Recap Video", "film", "Renders the sample, portrait")
                row("trail-recap-wide", "Recap Video · Landscape", "film", nil)
                row("trail-recap-sheet", "Recap Video Sheet", "slider.horizontal.3", "Settings, progress and result")
            } header: {
                Text(verbatim: "Screens")
            }
            Section {
                row("trail-lab", "Line & Motion Lab", "scribble.variable", "Compare line styles and animations")
                row("trail-share-card", "Share Card", "square.and.arrow.up.on.square", "Base map prototypes")
            } header: {
                Text(verbatim: "Explore")
            }
            Section {
                Picker(selection: $month) {
                    Text(verbatim: "3 days").tag(false)
                    Text(verbatim: "30 days").tag(true)
                } label: {
                    Text(verbatim: "Sample trip")
                }
                Picker(selection: $access) {
                    Text(verbatim: "Follow account").tag(TrailExportAccess.account)
                    Text(verbatim: "Pro").tag(TrailExportAccess.pro)
                    Text(verbatim: "Free").tag(TrailExportAccess.free)
                } label: {
                    Text(verbatim: "Pro access")
                }
            } footer: {
                Text(verbatim: "Free locks export and the Pro line and motion styles. 30 days repeats the Kyoto sample ten times.")
            }
        }
        .settingsStyle()
    }

    private func row(_ id: String, _ title: String, _ symbol: String, _ subtitle: String?) -> some View {
        Button { onOpen(id) } label: {
            TileRow(title, subtitle: subtitle, symbol: symbol, color: .kin, chevron: true)
        }
        .tint(.primary)
        .accessibilityIdentifier(id)
    }
}

final class DebugTrailLabController: UIHostingController<DebugTrailHub> {
    private var trip: TrailTrip { UserDefaults.standard.bool(forKey: "debug.trail.month") ? KyotoTrailSample.month : KyotoTrailSample.trip }

    init() {
        super.init(rootView: DebugTrailHub(onOpen: { _ in }))
        title = "Footprint Recap"
        rootView = DebugTrailHub { [weak self] id in self?.open(id) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func open(_ id: String) {
        if id.hasPrefix("share-card=") {
            FootprintShareViewController.present(DebugShareCardLink(String(id.dropFirst("share-card=".count)), sample: trip).model(), from: self)
            return
        }
        switch id {
        case "trail-finished":
            push(DebugTrailFinishedTrip(trip: trip) { [weak self] in self?.openDays() }, title: trip.title)
        case "trail-replay":
            let replay = UIHostingController(rootView: TrailProScope { TrailReplayView(trip: trip) { .kyotoSample } })
            replay.modalPresentationStyle = .fullScreen
            present(replay, animated: true)
        case "trail-days":
            openDays()
        case "trail-export":
            present(UIHostingController(rootView: TrailExportSheet(trip: trip)), animated: true)
        case "trail-recap", "trail-recap-wide":
            push(DebugRecapRender(trip: trip, aspect: id == "trail-recap" ? .portrait : .landscape), title: "Recap Video")
        case "trail-recap-sheet":
            let pro = UserDefaults.standard.string(forKey: "debug.trail.exportAccess").flatMap(TrailExportAccess.init)?.allows ?? BillingModel.shared.isPro
            let style = UserDefaults.standard.string(forKey: "trail.lineStyle").flatMap(TrailLineStyle.init) ?? .solid
            present(UIHostingController(rootView: TrailProScope {
                RecapVideoSheet(trip: trip, summary: .kyotoSample, style: style.available(pro: pro), pro: pro)
            }), animated: true)
        case "trail-lab":
            push(TrailProScope { TrailStyleLab(trip: trip) }, title: String(localized: "Line & Motion"))
        case "trail-share-card":
            push(DebugShareCardLab(sample: trip) { [weak self] source in
                guard let self else { return }
                FootprintShareViewController.present(source, from: self)
            }, title: "Share Card")
        default:
            break
        }
    }

    private func openDays() {
        push(DebugTrailDays(trip: trip), title: String(localized: "By Day"))
    }

    private func push(_ view: some View, title: String) {
        let controller = UIHostingController(rootView: view)
        controller.title = title
        controller.navigationItem.largeTitleDisplayMode = .never
        navigationController?.pushViewController(controller, animated: true)
    }
}
