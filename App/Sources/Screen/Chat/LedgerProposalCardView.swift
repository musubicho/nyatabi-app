import LedgerDomain
import LedgerPersistence
import SwiftUI

struct LedgerProposalCardView: View {
    var state: ProposalState
    var proposal: LedgerProposal?
    var myName: String?
    var myAvatar: String?
    var created: Ledger?
    var onAccept: () -> Void
    var onRevise: () -> Void
    var onOpen: () -> Void

    var body: some View {
        switch state {
        case .accepted: createdRow
        case .dismissed:
            Text("Replaced by a newer card").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        case .pending:
            if let proposal { card(proposal) } else {
                Label(ProposalError.malformed.localizedDescription, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    private func card(_ proposal: LedgerProposal) -> some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            HStack(spacing: Spacing.m + 2) {
                Image("cover-" + LedgerCovers.cover(type: proposal.cover ?? "", name: proposal.name))
                    .resizable().scaledToFit().frame(width: 72, height: 72)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(proposal.isTrip ? "New Trip" : "New Ledger").font(.caption.weight(.semibold)).foregroundStyle(Color.kin)
                    Text(proposal.name).font(.system(.title3, design: .rounded, weight: .bold))
                    Text(Self.meta(proposal)).font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let note = proposal.note, !note.isEmpty {
                Text(note)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Spacing.m).padding(.vertical, Spacing.s + 2)
                    .background(Color.pageBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            members(proposal)
            if let zone = Self.zoneLabel(proposal) {
                Label(zone, systemImage: "clock").font(.subheadline).foregroundStyle(.secondary)
            }
            if let stays = proposal.stays, !stays.isEmpty, let start = proposal.startsOn, let end = proposal.endsOn {
                StaysBar(stays: stays, startsOn: start, endsOn: end)
            }
            HStack(spacing: Spacing.s) {
                Spacer(minLength: 0)
                Button("Change", action: onRevise).buttonStyle(.glass)
                Button(proposal.isTrip ? "Create Trip" : "Create Ledger", action: onAccept).buttonStyle(.glassProminent)
            }
            .padding(.top, Spacing.m)
            .overlay(alignment: .top) { Divider() }
        }
        .padding(Spacing.l + 2)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius + 6, style: .continuous))
    }

    private var createdRow: some View {
        Button(action: onOpen) {
            HStack(spacing: Spacing.m) {
                Image("cover-" + LedgerCovers.cover(type: created?.type ?? proposal?.cover ?? "", name: created?.name ?? proposal?.name ?? ""))
                    .resizable().scaledToFit().frame(width: 48, height: 48)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(.white)
                            .frame(width: 20, height: 20)
                            .background(Color.matcha, in: Circle())
                            .overlay(Circle().stroke(Color.cardBackground, lineWidth: 2))
                            .offset(x: 4, y: 4)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(created?.name ?? proposal?.name ?? "").font(.body.weight(.semibold)).lineLimit(1)
                    Text(([String(localized: "Created")] + [proposal.map(Self.meta)].compactMap { $0 }).joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text("Open").font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tint)
            }
            .padding(.horizontal, Spacing.l).padding(.vertical, Spacing.m + 2)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius + 4, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(created == nil)
    }

    private func members(_ proposal: LedgerProposal) -> some View {
        let me = myName ?? proposal.myName ?? String(localized: "Me")
        let tints: [Color] = [.kin, .matcha, .secondary]
        return HStack(spacing: Spacing.s + 2) {
            HStack(spacing: -8) {
                ForEach(Array(([me] + proposal.members).prefix(4).enumerated()), id: \.offset) { index, name in
                    let tint = index == 0 ? Color.accentColor : tints[(index - 1) % tints.count]
                    Group {
                        if index == 0, let myAvatar {
                            AvatarView(name: name, avatar: myAvatar, size: 30)
                        } else {
                            Text(String(name.prefix(1)))
                                .font(.caption.weight(.bold)).foregroundStyle(tint)
                                .frame(width: 30, height: 30)
                                .background(tint.opacity(0.16), in: Circle())
                        }
                    }
                    .background(Color.cardBackground, in: Circle())
                    .overlay(Circle().stroke(Color.cardBackground, lineWidth: 2))
                }
            }
            .accessibilityHidden(true)
            (Text(me).foregroundStyle(.tint).fontWeight(.semibold)
                + Text(verbatim: proposal.members.map { String(localized: "list.separator", defaultValue: ", ") + $0 }.joined()).foregroundStyle(.secondary))
                .font(.subheadline)
                .accessibilityLabel(([String(localized: "\(me) (me)")] + proposal.members).formatted(.list(type: .and)))
        }
    }

    private static func meta(_ proposal: LedgerProposal) -> String {
        let currency = proposal.settlementCurrency.map { $0 == proposal.currency ? proposal.currency : String(localized: "Record in \(proposal.currency) · settle in \($0)") } ?? proposal.currency
        return [String(localized: "\(proposal.members.count + 1) people"), dateLabel(proposal), currency].compactMap { $0 }.joined(separator: " · ")
    }

    static func zoneLabel(_ proposal: LedgerProposal, here: TimeZone = .current) -> String? {
        guard let id = proposal.timeZone, let zone = TimeZone(identifier: id), let day = LocalClock.instant(proposal.startsOn, "12:00", id) else { return nil }
        let difference = zone.secondsFromGMT(for: day) - here.secondsFromGMT(for: day)
        guard difference != 0 else { return nil }
        let hours = Double(abs(difference)) / 3600
        let amount = hours == hours.rounded() ? String(Int(hours)) : String(format: "%.1f", hours)
        let name = zone.localizedName(for: .generic, locale: .current) ?? id
        return difference > 0 ? String(localized: "\(name), \(amount) h ahead of here") : String(localized: "\(name), \(amount) h behind here")
    }

    static func dateLabel(_ proposal: LedgerProposal) -> String? {
        DayFormat.range(proposal.startsOn, proposal.endsOn)
    }
}

private struct StaysBar: View {
    var stays: [LedgerProposal.Stay]
    var startsOn: String
    var endsOn: String

    private static let tints: [Color] = [.purple, .teal]

    var body: some View {
        let total = max(1, (LocalClock.days(from: startsOn, to: endsOn) ?? 0))
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Where to stay").font(.footnote).foregroundStyle(.secondary)
            GeometryReader { proxy in
                ForEach(Array(stays.enumerated()), id: \.offset) { index, stay in
                    let offset = CGFloat(LocalClock.days(from: startsOn, to: stay.checkIn) ?? 0) / CGFloat(total)
                    let width = CGFloat(LocalClock.days(from: stay.checkIn, to: stay.checkOut) ?? 1) / CGFloat(total)
                    let tint = Self.tints[index % Self.tints.count]
                    Text(verbatim: "\(stay.area) · \(String(localized: "\(LocalClock.days(from: stay.checkIn, to: stay.checkOut) ?? 1) nights"))")
                        .font(.footnote.weight(.semibold)).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.7)
                        .frame(width: max(0, proxy.size.width * width - 3), height: 34)
                        .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .offset(x: proxy.size.width * offset)
                }
            }
            .frame(height: 34)
        }
        .accessibilityElement(children: .combine)
    }
}

struct ProposalTargetChip: View {
    var current: Ledger?
    var options: [Ledger]
    var onSelect: (Ledger) -> Void

    var body: some View {
        Menu {
            ForEach(options) { ledger in
                Button { onSelect(ledger) } label: {
                    if ledger.id == current?.id { Label(ledger.name, systemImage: "checkmark") } else { Text(ledger.name) }
                }
            }
        } label: {
            HStack(spacing: Spacing.xs) {
                Text("Record to").foregroundStyle(.secondary)
                Text(current?.name ?? String(localized: "Choose a trip or ledger")).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.tint)
            .padding(.horizontal, Spacing.m)
            .frame(height: 32)
            .background(Color.accentColor.opacity(0.1), in: Capsule())
        }
        .accessibilityLabel("Record to \(current?.name ?? String(localized: "not selected"))")
    }
}
