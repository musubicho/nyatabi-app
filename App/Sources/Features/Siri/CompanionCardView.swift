import SwiftUI

struct CompanionCardView: View {
    struct Row: Identifiable {
        var companion: CompanionLocations.Companion
        var status: String
        var place: String?
        var distance: Measurement<UnitLength>?
        var waiting: Bool

        var id: String { companion.id.description }
    }

    let rows: [Row]
    let problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            if let problem {
                Text(problem).font(.subheadline)
            } else if rows.isEmpty {
                Text("No companions on this trip yet.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(rows) { row in line(row) }
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ row: Row) -> some View {
        HStack(spacing: Spacing.m) {
            AvatarView(name: row.companion.name, avatar: row.companion.avatar, size: 36)
                .opacity(CompanionTime.isStale(row.companion.fix) ? 0.55 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.companion.name).font(.body.weight(.medium))
                let location = [row.place.map { String(localized: "near \($0)") }, row.distance?.formatted(.measurement(width: .abbreviated, usage: .road))].compactMap(\.self)
                if !location.isEmpty {
                    Text(location.joined(separator: " · ")).font(.footnote).lineLimit(1)
                }
                Text(row.status).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Spacing.s)
            if row.waiting {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 16, height: 16)
            }
        }
    }
}
