import LedgerDomain
import LedgerPersistence
import SwiftUI

struct ReceiptImageStrip: View {
    var image: UIImage?
    var remote: Bool
    var height: CGFloat
    var scanning: Bool
    var onZoom: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            content
                .frame(maxWidth: .infinity)
                .frame(height: height, alignment: .top)
                .clipped()
            if scanning { ReceiptScanLine(height: height) }
            if image != nil {
                Button("放大查看", systemImage: "arrow.up.left.and.arrow.down.right", action: onZoom)
                    .labelStyle(.iconOnly)
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .padding(Spacing.s)
                    .accessibilityIdentifier("receipt-zoom")
            }
        }
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }

    @ViewBuilder
    private var content: some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: height > 200 ? .fit : .fill)
                .frame(maxWidth: .infinity, maxHeight: height, alignment: .top)
                .accessibilityLabel("小票凭证")
        } else if remote {
            VStack(spacing: Spacing.xs) {
                Image("state-receipt").resizable().scaledToFit().frame(width: 56, height: 56).accessibilityHidden(true)
                Text("图片在其他成员的设备上").font(.subheadline.weight(.semibold))
                Text("小票原图不会同步，账目与分摊已经同步过来了。").font(.caption).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .padding(Spacing.l)
            .frame(maxHeight: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("receipt-remote")
        } else {
            ProgressView().frame(maxHeight: .infinity)
        }
    }
}

private struct ReceiptScanLine: View {
    var height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lowered = false

    var body: some View {
        Capsule()
            .fill(Color.accentColor)
            .frame(height: 3)
            .shadow(color: Color.accentColor.opacity(0.5), radius: 8)
            .padding(.horizontal, Spacing.s)
            .offset(y: reduceMotion ? height / 2 : (lowered ? height - Spacing.m : Spacing.m))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { lowered = true }
            }
    }
}

struct ReceiptSkeletonCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("正在识别…").font(.footnote.weight(.semibold)).foregroundStyle(Color.accentColor)
            bar(0.6, 14)
            bar(0.4, 26)
            bar(0.8, 14)
            bar(0.7, 14)
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .receiptCard()
    }

    private func bar(_ fraction: CGFloat, _ height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.primary.opacity(0.07))
            .frame(height: height)
            .containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in (width - Spacing.l * 4) * fraction }
            .accessibilityHidden(true)
    }
}

struct ReceiptExpenseCard: View {
    var preview: ProposalPreview
    var handled: String?
    var planRow: ProposalPlanRow?
    var placeRow: ProposalPlaceRow?
    var onSelectPlan: (Plan?) -> Void = { _ in }
    var onSelectPlace: (Candidate?) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            if let handled { ReceiptHandledLabel(text: handled) }
            HStack(spacing: Spacing.m) {
                IconTile(symbol: CategoryStyle.symbol(for: preview.category), color: Color(uiColor: CategoryStyle.color(for: preview.category)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(preview.merchant).font(.body.weight(.medium)).accessibilityIdentifier("receipt-merchant")
                    Text([ExpenseDates.label(preview.occurredAt, preview.endsAt), preview.category].compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(preview.total.formatted)
                    .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                    .accessibilityIdentifier("receipt-amount")
                if let settled = preview.settled {
                    Text("≈ \(settled.formatted)").font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            VStack(spacing: Spacing.s) {
                row("付款") { Text(preview.payer).accessibilityIdentifier("receipt-payer") }
                row("分摊") { Text(split).accessibilityIdentifier("receipt-split") }
                if let planRow { row("行程") { ProposalPlanValue(row: planRow, onSelect: onSelectPlan) } }
                if let placeRow { row("地点") { ProposalPlaceValue(row: placeRow, onSelect: onSelectPlace) } }
            }
            .font(.subheadline)
            if preview.lines.count > 1 {
                Divider()
                VStack(spacing: Spacing.xs) {
                    ForEach(preview.lines.indices, id: \.self) { index in
                        let line = preview.lines[index]
                        HStack {
                            Text(line.quantity > 1 ? "\(line.name) × \(line.quantity)" : line.name)
                            Spacer(minLength: Spacing.s)
                            Text(line.amount.plainText).monospacedDigit()
                        }
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .receiptCard()
    }

    private var split: String {
        let lines = preview.lines
        guard let first = lines.first else { return "" }
        let uniform = Set(lines.map(\.consumers)).count == 1 && !lines.contains { $0.exact }
        return lines.count == 1 || uniform ? ProposalCardView.shortSplit(first) : "\(lines.count) 项"
    }

    private func row(_ title: String, @ViewBuilder value: () -> some View) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: Spacing.m)
            value()
        }
    }
}

struct ReceiptBookingCard: View {
    var proposal: BookingProposal
    var payment: Result<ProposalPreview, Error>?
    var myName: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            section("行程")
            BookingPlanRow(kind: proposal.booking.kind, title: BookingCardView.title(proposal), detail: BookingCardView.detail(proposal.booking))
            if let payment {
                Divider()
                section("记账")
                switch payment {
                case .success(let payment): BookingPaymentRow(payment: payment, kind: proposal.booking.kind, myName: myName)
                case .failure(let error):
                    Label(error.localizedDescription, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(.orange)
                }
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .receiptCard()
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
    }
}

struct ReceiptPlanCard: View {
    var plan: Plan

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ReceiptHandledLabel(text: "已更新行程")
            BookingPlanRow(kind: plan.kind, title: plan.title, detail: BookingCardView.detail(PlanDraftInput(
                kind: plan.kind, title: plan.title, startDate: plan.startDate, startTime: plan.startTime, endDate: plan.endDate,
                endTime: plan.endTime, confirmation: plan.confirmation)))
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .receiptCard()
    }
}

private struct ReceiptHandledLabel: View {
    var text: String

    var body: some View {
        Label(text, systemImage: "checkmark.circle.fill")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color.matcha)
            .accessibilityIdentifier("receipt-handled")
    }
}

struct ReceiptNoticeCard: View {
    struct Action {
        var title: String
        var id: String
        var run: () -> Void
        init(_ title: String, _ id: String, _ run: @escaping () -> Void) {
            self.title = title
            self.id = id
            self.run = run
        }
    }

    var title: String
    var detail: String?
    var secondary: Action?
    var primary: Action?

    var body: some View {
        VStack(spacing: Spacing.s) {
            Text(title)
                .font(.system(.headline, design: .rounded, weight: .bold))
                .accessibilityIdentifier("receipt-notice")
            if let detail, !detail.isEmpty {
                Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(4)
            }
            if secondary != nil || primary != nil {
                HStack(spacing: Spacing.s) {
                    if let secondary {
                        Button(action: secondary.run) {
                            Text(secondary.title).frame(maxWidth: .infinity, minHeight: 44)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                        }
                        .accessibilityIdentifier(secondary.id)
                    }
                    if let primary {
                        Button(action: primary.run) {
                            Text(primary.title).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 44)
                                .background(Color.accentColor, in: Capsule())
                        }
                        .accessibilityIdentifier(primary.id)
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .buttonStyle(.plain)
                .padding(.top, Spacing.xs)
            }
        }
        .multilineTextAlignment(.center)
        .padding(Spacing.l)
        .frame(maxWidth: .infinity)
        .receiptCard()
    }
}

private extension View {
    func receiptCard() -> some View {
        background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }
}
