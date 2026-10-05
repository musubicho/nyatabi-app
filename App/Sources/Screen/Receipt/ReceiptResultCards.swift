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
                Button("Zoom In", systemImage: "arrow.up.left.and.arrow.down.right", action: onZoom)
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
                .accessibilityLabel("Receipt")
        } else if remote {
            VStack(spacing: Spacing.xs) {
                Image("state-receipt").resizable().scaledToFit().frame(width: 56, height: 56).accessibilityHidden(true)
                Text("The photo is on another member's device").font(.subheadline.weight(.semibold))
                Text("Receipt photos don't sync; the expense and split already have.").font(.caption).foregroundStyle(.secondary)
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
            Text("Reading…").font(.footnote.weight(.semibold)).foregroundStyle(Color.accentColor)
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
                    Text([ExpenseDates.label(preview.occurredAt, preview.endsAt), CategoryPresets.displayName(for: preview.category)].compactMap { $0 }.joined(separator: " · "))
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
                row(String(localized: "Paid by")) { Text(preview.payer).accessibilityIdentifier("receipt-payer") }
                row(String(localized: "Split")) { Text(split).accessibilityIdentifier("receipt-split") }
                if let planRow { row(String(localized: "Plan")) { ProposalPlanValue(row: planRow, onSelect: onSelectPlan) } }
                if let placeRow { row(String(localized: "Place")) { ProposalPlaceValue(row: placeRow, onSelect: onSelectPlace) } }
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
        let uniform = Set(lines.map(\.consumers)).count == 1 && Set(lines.map(\.treat)).count == 1 && !lines.contains { $0.exact }
        return lines.count == 1 || uniform ? first.shortSplit : String(localized: "\(lines.count) items")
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
            section(String(localized: "Plan"))
            BookingPlanRow(kind: proposal.booking.kind, title: BookingCardConfiguration.title(proposal), detail: BookingCardConfiguration.detail(proposal.booking))
            if let payment {
                Divider()
                section(String(localized: "Expense"))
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
            ReceiptHandledLabel(text: String(localized: "Plan updated"))
            BookingPlanRow(kind: plan.kind, title: plan.title, detail: BookingCardConfiguration.detail(PlanDraftInput(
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
                        Button(secondary.title, action: secondary.run)
                            .buttonStyle(.bordered)
                            .tint(.secondary)
                            .accessibilityIdentifier(secondary.id)
                    }
                    if let primary {
                        Button(primary.title, action: primary.run)
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier(primary.id)
                    }
                }
                .buttonBorderShape(.capsule)
                .controlSize(.small)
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
