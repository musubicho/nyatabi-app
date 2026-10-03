import LedgerDomain
import LedgerPersistence
import SwiftUI

struct PlanProposalCardView: View {
    var state: ProposalState
    var proposal: Result<PlanProposal, Error>
    var addedTitles: Set<String>
    var onAccept: ([Int]) -> Void
    var onDismiss: () -> Void
    var onOpen: () -> Void
    var route: PlanRouteModel?
    var onExpandMap: () -> Void = {}

    @State private var unselected: Set<Int> = []

    static func key(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let route, route.showsMap { mapHeader(route) }
            content.padding(16)
        }
        .clipShape(RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        .chatCard()
        .opacity(state == .dismissed ? 0.55 : 1)
        .padding(.vertical, 4)
        .task { route?.start() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch proposal {
            case .success(let proposal):
                let rows = visibleRows(proposal)
                Label(proposal.plans.allSatisfy { $0.startDate == nil } ? "Want to go · \(proposal.plans.count)" : "Plans · \(proposal.plans.count)", systemImage: "star")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                VStack(spacing: 0) {
                    ForEach(rows, id: \.self) { index in
                        row(proposal.plans[index], index: index)
                        if index != rows.last { Divider().padding(.leading, 44) }
                    }
                }
                footer(count: proposal.plans.count - unselected.count, added: rows.count)
            case .failure(let error):
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }
    }

    private func mapHeader(_ route: PlanRouteModel) -> some View {
        let ready = route.places.count >= 2
        return ZStack {
            if ready { PlanRouteMapView(model: route).safeAreaPadding(EdgeInsets(top: 52, leading: 28, bottom: 28, trailing: 28)) } else { Color.pageBackground.overlay(ProgressView()) }
        }
        .frame(height: 196)
        .overlay(alignment: .topTrailing) {
            if ready {
                Button("Expand Map", systemImage: "arrow.up.left.and.arrow.down.right", action: onExpandMap)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .padding(Spacing.s)
            }
        }
        .overlay(alignment: .topLeading) {
            if ready {
                Text(Self.summary(route))
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.cardBackground.opacity(0.92), in: Capsule())
                    .padding(10)
            }
        }
    }

    static func summary(_ route: PlanRouteModel) -> String {
        let order = route.order
        var parts: [String] = []
        let days = Set(order.map { route.items[$0].startDate })
        if days.count == 1, let day = days.first ?? nil, let date = LocalClock.instant(day, "12:00", "UTC") {
            parts.append(date.formatted(Date.FormatStyle(timeZone: TimeZone(identifier: "UTC")!).month(.abbreviated).day()))
        }
        parts.append(String(localized: "\(order.count) stops"))
        let legs = route.route.legs
        let times = legs.compactMap { leg in leg.mode.flatMap { leg.times[$0] } }
        if !legs.isEmpty, times.count == legs.count {
            parts.append(String(localized: "\(TravelModeStyle.duration(times.reduce(0, +))) on the road"))
        }
        return parts.joined(separator: " · ")
    }

    private func visibleRows(_ proposal: PlanProposal) -> [Int] {
        guard state == .accepted else { return Array(proposal.plans.indices) }
        return proposal.plans.indices.filter { addedTitles.contains(Self.key(proposal.plans[$0].title)) }
    }

    private func row(_ item: PlanProposal.Item, index: Int) -> some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            if let number = route?.numbered.firstIndex(of: index) { StopNumberTile(number: number + 1) } else { PlanTile(kind: item.kind) }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.body.weight(.semibold))
                Text(detail(item)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if state == .pending {
                Button {
                    if unselected.contains(index) { unselected.remove(index) } else { unselected.insert(index) }
                } label: {
                    Image(systemName: unselected.contains(index) ? "circle" : "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(unselected.contains(index) ? Color.secondary : Color.accentColor)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(unselected.contains(index) ? "Select “\(item.title)”" : "Don't add “\(item.title)”")
            }
        }
        .padding(.vertical, 8)
    }

    private func detail(_ item: PlanProposal.Item) -> String {
        var parts: [String] = []
        if let date = item.startDate { parts.append([Self.monthDay(date), item.startTime].compactMap { $0 }.joined(separator: " ")) }
        parts.append(PlanStyle.label(for: item.kind))
        if let area = item.place?.area, !area.isEmpty { parts.append(area) }
        if let note = item.note, !note.isEmpty { parts.append(note) }
        return parts.joined(separator: " · ")
    }

    private static func monthDay(_ date: String) -> String {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        return parts.count == 3 ? "\(parts[1])/\(parts[2])" : date
    }

    @ViewBuilder
    private func footer(count: Int, added: Int) -> some View {
        switch state {
        case .pending:
            HStack(spacing: Spacing.s) {
                Spacer()
                Button("Not Now", role: .cancel, action: onDismiss).buttonStyle(.glass)
                Button("Add \(count)") {
                    guard case .success(let proposal) = proposal else { return }
                    onAccept(proposal.plans.indices.filter { !unselected.contains($0) })
                }
                .buttonStyle(.glassProminent)
                .disabled(count == 0)
            }
        case .accepted:
            HStack {
                Label("Added \(added)", systemImage: "checkmark.circle.fill").foregroundStyle(Color.matcha)
                Spacer()
                Button("Open Plans", action: onOpen).buttonStyle(.glass)
            }
        case .dismissed:
            Text("Dismissed").font(.subheadline).foregroundStyle(.secondary)
        }
    }
}
