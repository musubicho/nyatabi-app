import LedgerDomain
import LedgerPersistence
import SwiftUI

struct LedgerProposalCardView: View {
    var state: ProposalState
    var proposal: LedgerProposal?
    var myName: String?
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
        VStack(alignment: .leading, spacing: 0) {
            Label("新建账本", systemImage: "suitcase.rolling.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.bottom, Spacing.s)
            field("名称") { Text(proposal.name).fontWeight(.medium) }
            if let note = proposal.note, !note.isEmpty { field("描述") { Text(note) } }
            field("成员") { members(proposal) }
            field("币种") {
                Text(proposal.settlementCurrency.map { $0 == proposal.currency ? proposal.currency : "\(proposal.currency) 记账 · \($0) 结算" } ?? proposal.currency)
            }
            if let dates = Self.dateLabel(proposal) { field("日期", last: true) { Text(dates) } }
            HStack(spacing: Spacing.s) {
                Button("改一下", action: onRevise).buttonStyle(.bordered)
                Button("创建账本", action: onAccept).buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
            .frame(maxWidth: .infinity)
            .padding(.top, Spacing.m)
        }
        .padding(Spacing.m)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }

    private var createdRow: some View {
        Button(action: onOpen) {
            HStack(spacing: Spacing.m) {
                Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(Color.matcha)
                    .frame(width: 28, height: 28).background(Color.matcha.opacity(0.16), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("已创建 \(created?.name ?? proposal?.name ?? "")").font(.subheadline.weight(.semibold))
                    if let proposal { Text(Self.meta(proposal)).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                Text("打开账本").font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tint)
            }
            .padding(Spacing.m)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(created == nil)
    }

    private func members(_ proposal: LedgerProposal) -> some View {
        let me = myName ?? proposal.myName ?? "我"
        return HStack(spacing: Spacing.xs) {
            Text("\(me)（我）").font(.footnote.weight(.medium)).foregroundStyle(.tint)
                .padding(.horizontal, Spacing.s).padding(.vertical, Spacing.xs)
                .background(Color.accentColor.opacity(0.12), in: Capsule())
            ForEach(proposal.members, id: \.self) { name in
                Text(name).font(.footnote.weight(.medium))
                    .padding(.horizontal, Spacing.s).padding(.vertical, Spacing.xs)
                    .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
            }
        }
    }

    private func field<Content: View>(_ title: String, last: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: Spacing.s)
            content().multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
        .padding(.vertical, Spacing.s + 2)
        .overlay(alignment: .bottom) { if !last { Divider() } }
    }

    private static func meta(_ proposal: LedgerProposal) -> String {
        ["\(proposal.members.count + 1) 人", dateLabel(proposal), proposal.currency].compactMap { $0 }.joined(separator: " · ")
    }

    static func dateLabel(_ proposal: LedgerProposal) -> String? {
        func parts(_ day: String) -> (Int, Int)? {
            let pieces = day.split(separator: "-").compactMap { Int($0) }
            return pieces.count == 3 ? (pieces[1], pieces[2]) : nil
        }
        let start = proposal.startsOn.flatMap(parts)
        let end = proposal.endsOn.flatMap(parts)
        switch (start, end) {
        case let ((m1, d1)?, (m2, d2)?): return m1 == m2 ? "\(m1)月\(d1)日 – \(d2)日" : "\(m1)月\(d1)日 – \(m2)月\(d2)日"
        case let ((m, d)?, nil): return "\(m)月\(d)日起"
        case let (nil, (m, d)?): return "至 \(m)月\(d)日"
        default: return nil
        }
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
                Text(current?.name ?? "选择账本").lineLimit(1)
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
