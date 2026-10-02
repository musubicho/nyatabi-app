import LedgerDomain
import SwiftUI

struct HomeHeroView: View {
    var row: HomeRow
    var day: TripDay?
    var stage: TripStage?
    var returned = false
    var next: Plan?
    var onScan: (ReceiptSource) -> Void
    var onWrite: () -> Void
    var onOpen: () -> Void = {}
    var onSettle: () -> Void = {}
    var onFinish: () -> Void = {}
    var onNavigate: (Plan) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            HStack(alignment: .top, spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(caption).font(.custom("Hiragino Mincho ProN", size: 13).weight(.heavy))
                        .foregroundStyle(row.ledger.isTrip ? Color.accentColor : Color.kin)
                        .accessibilityIdentifier("hero-caption")
                    Text(row.ledger.name).font(.title2.weight(.bold)).lineLimit(2)
                    Text(meta).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 92)
            }
            if !row.ledger.isTrip {
                HomeLedgerHero(row: row)
                HStack(spacing: Spacing.s) {
                    Spacer(minLength: Spacing.s)
                    if !row.isReadOnly { writeButtons(accentScan: true) }
                }
            } else if case .upcoming = stage, let start = row.ledger.startsOn, let end = row.ledger.endsOn {
                TripProgressGrid(progress: TripProgress(plans: row.plans, startsOn: start, endsOn: end))
                HStack(spacing: Spacing.s) {
                    if !row.isReadOnly { writeButtons(accentScan: false) }
                    Spacer(minLength: Spacing.s)
                    primary("Open Trip", id: "hero-open", action: onOpen)
                }
            } else if returned {
                back
            } else {
                live
            }
        }
        .padding(18)
        .padding(.top, Spacing.xs)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.top, Self.overhang)
        .overlay(alignment: .topTrailing) {
            Image("cover-" + LedgerCovers.cover(type: row.ledger.type, name: row.ledger.name))
                .resizable().scaledToFit()
                .frame(width: 92, height: 92)
                .padding(.trailing, 12)
                .shadow(color: .black.opacity(0.12), radius: 8, y: 6)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var live: some View {
        if let day {
            KnotCord(day: day).frame(height: 28)
            if let next { upNext(next) }
        }
        HStack(alignment: .center, spacing: Spacing.l) {
            Self.stat(String(localized: "Today"), row.today.formatted, detail: row.todayCount > 0 ? String(localized: "\(row.todayCount) expenses") : nil, tint: .primary)
            Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1, height: 36)
            Self.stat(balanceLabel, balanceAmount, detail: nil, tint: row.tone.tint)
        }
        .padding(.top, Spacing.m)
        .overlay(alignment: .top) { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1) }
        HStack(spacing: Spacing.s) {
            faces
            Spacer(minLength: Spacing.s)
            if !row.isReadOnly { writeButtons(accentScan: true) }
        }
    }

    @ViewBuilder
    private var back: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(balanceLabel).font(.caption).foregroundStyle(.secondary)
            Text(row.tone == .neutral ? String(localized: "Settled up") : balanceAmount)
                .font(.system(.largeTitle, design: .rounded, weight: .semibold)).monospacedDigit()
                .foregroundStyle(row.tone.tint).lineLimit(1).minimumScaleFactor(0.6)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hero-balance")
        if row.openItems > 0 {
            Text("\(row.openItems) receipts still to process").font(.footnote).foregroundStyle(.secondary)
        }
        if !row.isReadOnly {
            HStack(spacing: Spacing.s) {
                writeButtons(accentScan: false)
                Spacer(minLength: Spacing.s)
                if (row.net?.minor ?? 0) == 0 {
                    primary("Mark as Done", id: "hero-finish", action: onFinish)
                } else {
                    primary("Settle Up", id: "hero-settle", action: onSettle)
                }
            }
        }
    }

    @ViewBuilder
    private func writeButtons(accentScan: Bool) -> some View {
        Button("Add Expense", action: onWrite)
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .tint(.primary)
            .font(.subheadline.weight(.semibold))
            .accessibilityIdentifier("hero-write")
        Group {
            if accentScan { scanMenu.buttonStyle(.glassProminent) } else { scanMenu.buttonStyle(.glass).tint(.primary) }
        }
        .buttonBorderShape(.capsule)
        .font(.subheadline.weight(.semibold))
        .accessibilityIdentifier("hero-scan")
    }

    private var scanMenu: some View {
        Menu {
            Button("Take Photo", systemImage: "camera") { onScan(.camera) }
            Button("Photo Library", systemImage: "photo.on.rectangle") { onScan(.library) }
        } label: {
            HStack(spacing: Spacing.xs) {
                MusubiIcon(symbol: "camera.fill", size: 18, monochrome: true)
                Text("Scan Receipt")
            }
        } primaryAction: { onScan(.camera) }
    }

    private func primary(_ title: LocalizedStringKey, id: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .font(.subheadline.weight(.semibold))
            .accessibilityIdentifier(id)
    }

    private func upNext(_ plan: Plan) -> some View {
        HStack(spacing: Spacing.m) {
            PlanTile(kind: plan.kind)
            VStack(alignment: .leading, spacing: 2) {
                Text("Up next · \(plan.startTime ?? "")").font(.caption).foregroundStyle(.secondary)
                Text(plan.title).font(.body.weight(.semibold)).lineLimit(1)
            }
            Spacer(minLength: 0)
            if plan.placeId != nil {
                Button { onNavigate(plan) } label: {
                    Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                        .frame(width: 44, height: 44)
                        .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Directions to \(plan.title)")
            }
        }
        .padding(Spacing.m)
        .background(Color.pageBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private static let overhang: CGFloat = 34

    private var caption: String {
        guard row.ledger.isTrip else { return String(localized: "This month · \(Date().formatted(.dateTime.month(.abbreviated)))") }
        if case .upcoming(let days) = stage { return String(localized: "Before the trip · \(days) days to go") }
        if returned, let end = row.ledger.endsOn { return String(localized: "Back · ended \(Self.monthDay(end))") }
        guard let day else { return String(localized: "Recent") }
        return "\(TripDayText.day(day.index)) · \(TripDayText.length(day.count))"
    }

    private var meta: String {
        var parts = [String(localized: "\(row.members) people")]
        guard let start = row.ledger.startsOn, let end = row.ledger.endsOn else { return parts[0] }
        if returned {
            parts.append(String(localized: "\((LocalClock.days(from: start, to: end) ?? 0) + 1) days"))
            parts.append(String(localized: "Total \(row.total.formatted)"))
        } else {
            parts.append(DayFormat.range(start, end) ?? "")
            parts.append(String(localized: "Settle in \(row.ledger.settlementCurrency)"))
        }
        return parts.joined(separator: " · ")
    }

    private var balanceLabel: String {
        switch row.tone {
        case .owe: String(localized: "You owe")
        case .receive: String(localized: "You're owed")
        case .warning, .neutral: String(localized: "Balance")
        }
    }

    private var balanceAmount: String {
        switch row.tone {
        case .owe, .receive: row.net.map { Money(minor: abs($0.minor), currency: $0.currency).formatted } ?? ""
        case .warning, .neutral: row.status
        }
    }

    static func stat(_ label: String, _ value: String, detail: String?, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                Text(value).font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.7)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var faces: some View {
        HStack(spacing: -8) {
            ForEach(Array(row.faces.prefix(5).enumerated()), id: \.offset) { _, face in
                AvatarView(name: face.name, avatar: face.avatar, size: 28)
                    .overlay(Circle().strokeBorder(Color.cardBackground, lineWidth: 2))
            }
        }
        .accessibilityHidden(true)
    }

    private static func monthDay(_ day: String) -> String {
        DayFormat.monthDay(day) ?? day
    }
}

extension HomeRow.Tone {
    var tint: Color {
        switch self {
        case .owe: .accentColor
        case .receive: .matcha
        case .warning: .orange
        case .neutral: .secondary
        }
    }
}
