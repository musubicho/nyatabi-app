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
            Text("已被新卡片取代").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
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
                    Text(proposal.isTrip ? "新旅行" : "新账本").font(.caption.weight(.semibold)).foregroundStyle(Color.kin)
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
                Button("改一下", action: onRevise).buttonStyle(.glass)
                Button(proposal.isTrip ? "建立行程" : "创建账本", action: onAccept).buttonStyle(.glassProminent)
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
                    Text(([proposal?.isTrip == true ? "已建立" : "已创建"] + [proposal.map(Self.meta)].compactMap { $0 }).joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text("打开").font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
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
        let me = myName ?? proposal.myName ?? "我"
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
                + Text(proposal.members.map { "、" + $0 }.joined()).foregroundStyle(.secondary))
                .font(.subheadline)
                .accessibilityLabel(([me + "，我"] + proposal.members).joined(separator: "、"))
        }
    }

    private static func meta(_ proposal: LedgerProposal) -> String {
        let currency = proposal.settlementCurrency.map { $0 == proposal.currency ? proposal.currency : "\(proposal.currency) 记账 · \($0) 结算" } ?? proposal.currency
        return ["\(proposal.members.count + 1) 人", dateLabel(proposal), currency].compactMap { $0 }.joined(separator: " · ")
    }

    static func zoneLabel(_ proposal: LedgerProposal, here: TimeZone = .current) -> String? {
        guard let id = proposal.timeZone, let zone = TimeZone(identifier: id), let day = LocalClock.instant(proposal.startsOn, "12:00", id) else { return nil }
        let difference = zone.secondsFromGMT(for: day) - here.secondsFromGMT(for: day)
        guard difference != 0 else { return nil }
        let hours = Double(abs(difference)) / 3600
        let amount = hours == hours.rounded() ? String(Int(hours)) : String(format: "%.1f", hours)
        let name = zone.localizedName(for: .generic, locale: Locale(identifier: "zh-Hans")) ?? id
        return "\(name)，比这里\(difference > 0 ? "快" : "慢") \(amount) 小时"
    }

    static func dateLabel(_ proposal: LedgerProposal) -> String? {
        func parts(_ day: String) -> (Int, Int)? {
            let pieces = day.split(separator: "-").compactMap { Int($0) }
            return pieces.count == 3 ? (pieces[1], pieces[2]) : nil
        }
        let start = proposal.startsOn.flatMap(parts)
        let end = proposal.endsOn.flatMap(parts)
        switch (start, end) {
        case let ((m1, d1)?, (m2, d2)?) where m1 == m2 && d1 == d2: return "\(m1)月\(d1)日"
        case let ((m1, d1)?, (m2, d2)?): return m1 == m2 ? "\(m1)月\(d1)日 – \(d2)日" : "\(m1)月\(d1)日 – \(m2)月\(d2)日"
        case let ((m, d)?, nil): return "\(m)月\(d)日起"
        case let (nil, (m, d)?): return "至 \(m)月\(d)日"
        default: return nil
        }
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
            Text("住在哪").font(.footnote).foregroundStyle(.secondary)
            GeometryReader { proxy in
                ForEach(Array(stays.enumerated()), id: \.offset) { index, stay in
                    let offset = CGFloat(LocalClock.days(from: startsOn, to: stay.checkIn) ?? 0) / CGFloat(total)
                    let width = CGFloat(LocalClock.days(from: stay.checkIn, to: stay.checkOut) ?? 1) / CGFloat(total)
                    let tint = Self.tints[index % Self.tints.count]
                    Text("\(stay.area) · \(LocalClock.days(from: stay.checkIn, to: stay.checkOut) ?? 1) 晚")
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
                Text("记到").foregroundStyle(.secondary)
                Text(current?.name ?? "选择旅行或账本").lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.tint)
            .padding(.horizontal, Spacing.m)
            .frame(height: 32)
            .background(Color.accentColor.opacity(0.1), in: Capsule())
        }
        .accessibilityLabel("记到 \(current?.name ?? "未选择")")
    }
}
