import LedgerDomain
import LedgerPersistence
import SwiftUI

struct BalanceCardView: View {
    var settlement: Settlement
    var myParticipantId: EntityID?
    var participants: [Participant] = []
    var onSettle: (PlannedTransfer) -> Void = { _ in }
    #if DEBUG
    @State private var showsTransfers = PromoScene.launched != nil
    #else
    @State private var showsTransfers = false
    #endif

    var body: some View {
        if !settlement.missingRates.isEmpty {
            Label(CurrencyPresets.missingRatesNotice(settlement.missingRates), systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.orange)
        }
        if settlement.transfers.isEmpty {
            if !settlement.rows.isEmpty && settlement.missingRates.isEmpty {
                HStack(spacing: Spacing.m) {
                    Image(.mascot).resizable().scaledToFit().frame(width: 72, height: 72).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("Everyone's settled up").font(.headline)
                        Text("No repayments needed").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    SettledStamp()
                }
                .padding(.vertical, 4)
            }
        } else {
            NetBalanceChart(rows: settlement.rows, myParticipantId: myParticipantId, avatar: avatar)
                .padding(.vertical, Spacing.xs)
            Button {
                withAnimation(.snappy) { showsTransfers.toggle() }
            } label: {
                HStack {
                    Text("\(settlement.transfers.count) transfers settle everyone")
                    Spacer(minLength: Spacing.s)
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(showsTransfers ? 180 : 0))
                }
                .font(.footnote)
                .foregroundStyle(Color.accentColor)
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showsTransfers ? Text("Expanded") : Text("Collapsed"))
            if showsTransfers {
                ForEach(orderedTransfers, id: \.self) { transfer in
                    Button { onSettle(transfer) } label: {
                        TransferRow(
                            from: settlement.name(transfer.from), fromAvatar: avatar(transfer.from),
                            to: settlement.name(transfer.to), toAvatar: avatar(transfer.to),
                            amount: Money(minor: transfer.minor, currency: settlement.currency),
                            involvesMe: transfer.from == myParticipantId || transfer.to == myParticipantId
                        )
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Record this repayment")
                }
            }
        }
    }

    private var orderedTransfers: [PlannedTransfer] {
        let involves = { (transfer: PlannedTransfer) in transfer.from == myParticipantId || transfer.to == myParticipantId }
        return settlement.transfers.filter(involves) + settlement.transfers.filter { !involves($0) }
    }

    private func avatar(_ id: EntityID) -> String? {
        participants.first { $0.id == id }?.avatar
    }
}

struct SettleActionButton: View {
    var settlement: Settlement
    var myParticipantId: EntityID?
    var onSettle: (PlannedTransfer) -> Void

    var body: some View {
        if let transfer = settlement.transfers.first(where: { $0.from == myParticipantId || $0.to == myParticipantId }) {
            let amount = Money(minor: transfer.minor, currency: settlement.currency).formatted
            Button { onSettle(transfer) } label: {
                Text(transfer.from == myParticipantId
                     ? String(localized: "Record \(amount) to \(settlement.name(transfer.to))")
                     : String(localized: "Record \(amount) from \(settlement.name(transfer.from))"))
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .padding(.horizontal, Spacing.l)
            .padding(.bottom, Spacing.s)
        }
    }
}

private struct NetBalanceChart: View {
    var rows: [SettlementRow]
    var myParticipantId: EntityID?
    var avatar: (EntityID) -> String?

    private static let nameWidth: CGFloat = 76
    private static let amountWidth: CGFloat = 92
    private static let gap: CGFloat = 10

    var body: some View {
        let peak = rows.map { abs($0.net.minor) }.max() ?? 0
        VStack(spacing: 0) {
            HStack(spacing: Self.gap) {
                Color.clear.frame(width: 26 + Self.gap + Self.nameWidth, height: 1)
                HStack {
                    Text("Owes")
                    Spacer(minLength: 0)
                    Text("Gets back")
                }
                Color.clear.frame(width: Self.amountWidth, height: 1)
            }
            .font(.caption)
            .foregroundStyle(Color(uiColor: .secondaryLabel))
            .padding(.bottom, Spacing.xs)
            ForEach(ordered, id: \.participantId) { row in
                line(row, peak: peak)
            }
        }
    }

    private var ordered: [SettlementRow] {
        rows.sorted { a, b in
            let rank = { (row: SettlementRow) in row.net.minor > 0 ? 0 : row.net.minor < 0 ? 1 : 2 }
            return rank(a) != rank(b) ? rank(a) < rank(b) : abs(a.net.minor) > abs(b.net.minor)
        }
    }

    private func line(_ row: SettlementRow, peak: Int64) -> some View {
        let isMe = row.participantId == myParticipantId
        let net = row.net.minor
        let tint: Color = net > 0 ? .matcha : isMe ? .accentColor : .primary
        let name = isMe ? String(localized: "You") : row.participantName
        let amount = Money(minor: abs(net), currency: row.net.currency).formatted
        return HStack(spacing: Self.gap) {
            AvatarView(name: row.participantName, avatar: avatar(row.participantId), size: 26)
            Text(verbatim: name)
                .font(.subheadline.weight(isMe ? .semibold : .regular))
                .lineLimit(1)
                .frame(width: Self.nameWidth, alignment: .leading)
            NetBar(value: net, peak: peak, color: net < 0 && !isMe ? Color.primary.opacity(0.75) : tint)
            Group {
                if net == 0 {
                    Text("Settled").foregroundStyle(Color(uiColor: .secondaryLabel))
                } else {
                    Text(verbatim: (net > 0 ? "+" : "\u{2212}") + amount).fontWeight(.semibold).monospacedDigit().foregroundStyle(tint)
                }
            }
            .font(.subheadline)
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(width: Self.amountWidth, alignment: .trailing)
        }
        .frame(height: 40)
        .padding(.horizontal, Spacing.s)
        .background(isMe ? Color.pageBackground : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, -Spacing.s)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(net == 0 ? String(localized: "\(name), settled") : net > 0 ? String(localized: "\(name) gets back \(amount)") : String(localized: "\(name) owes \(amount)"))
    }
}

private struct NetBar: View {
    var value: Int64
    var peak: Int64
    var color: Color

    var body: some View {
        Canvas { context, size in
            let mid = (size.width / 2).rounded()
            context.fill(Path(CGRect(x: mid - 0.5, y: 0, width: 1, height: size.height)), with: .color(.primary.opacity(0.15)))
            guard value != 0, peak > 0 else {
                context.fill(Path(ellipseIn: CGRect(x: mid - 3, y: size.height / 2 - 3, width: 6, height: 6)), with: .color(.secondary))
                return
            }
            let height: CGFloat = 10
            let y = (size.height - height) / 2
            let length = max(4, (mid - 1) * CGFloat(abs(value)) / CGFloat(peak))
            let rect = value > 0
                ? CGRect(x: mid + 0.5, y: y, width: length, height: height)
                : CGRect(x: mid - 0.5 - length, y: y, width: length, height: height)
            let radii = value > 0
                ? RectangleCornerRadii(bottomTrailing: 5, topTrailing: 5)
                : RectangleCornerRadii(topLeading: 5, bottomLeading: 5)
            context.fill(Path(roundedRect: rect, cornerRadii: radii), with: .color(color))
        }
        .accessibilityHidden(true)
    }
}

private struct TransferRow: View {
    var from: String
    var fromAvatar: String?
    var to: String
    var toAvatar: String?
    var amount: Money
    var involvesMe: Bool

    var body: some View {
        HStack(spacing: Spacing.m) {
            HStack(spacing: 3) {
                AvatarView(name: from, avatar: fromAvatar, size: 26)
                Image(systemName: "arrow.right").font(.caption2.weight(.bold)).foregroundStyle(Color(uiColor: .tertiaryLabel))
                AvatarView(name: to, avatar: toAvatar, size: 26)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(from).font(.subheadline.weight(involvesMe ? .semibold : .regular))
                    .foregroundStyle(involvesMe ? Color(uiColor: .label) : Color(uiColor: .secondaryLabel))
                Text("To \(to)").font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
            }
            .lineLimit(1)
            Spacer(minLength: Spacing.s)
            Text(amount.formatted)
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(involvesMe ? Color.accentColor : Color.primary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(from) pays \(to) \(amount.formatted)")
    }
}
