import LedgerSync
import SwiftUI
import UIKit

struct UsageSummaryView: View {
    private enum Window: String, CaseIterable {
        case hour = "1h", day = "24h", week = "7d"
    }

    private enum State {
        case loading, unavailable, loaded(UsageSummary)
    }

    @State private var window = Window.day
    @State private var state = State.loading

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.l) {
                Picker("Window", selection: $window) {
                    ForEach(Window.allCases, id: \.self) { Text(verbatim: $0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                switch state {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity).padding(Spacing.xl)
                case .unavailable:
                    Text("Usage is unavailable here.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(Spacing.xl)
                case .loaded(let summary):
                    loaded(summary)
                }
                Text("Cloud calls only. Local AI and LobeHub run on this iPhone and are listed per conversation.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(Spacing.l)
        }
        .background(Color.pageBackground)
        .task {
            guard let token = AISource.sessionToken,
                  let summary = try? await AppServices.relay.usageSummary(sessionToken: token) else {
                state = .unavailable
                return
            }
            state = .loaded(summary)
        }
    }

    private func loaded(_ summary: UsageSummary) -> some View {
        let buckets = summary.windows[window.rawValue] ?? [:]
        let all = buckets["all"]
        let kinds = buckets.filter { $0.key != "all" }.sorted { $0.value.calls > $1.value.calls }
        return VStack(alignment: .leading, spacing: Spacing.l) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Spent · this account").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Text(verbatim: UsageFormat.cost(all?.costMicros ?? 0))
                    .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                Text(verbatim: String(localized: "\(all?.calls ?? 0) calls") + quota(summary.quota))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(Spacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
            HStack(spacing: Spacing.s) {
                tile("Hit", UsageFormat.percent(all?.hitRate))
                tile("Steady hit", UsageFormat.percent(all?.steadyHitRate))
                tile("TTFT p50", UsageFormat.seconds(all?.ttftP50.map { $0 / 1000 }))
            }
            table(kinds)
        }
    }

    private func quota(_ quota: UsageSummary.Quota) -> String {
        guard quota.budgetMicros > 0 else { return "" }
        return " · " + String(localized: "quota used \(UsageFormat.percent(Double(quota.spentMicros) / Double(quota.budgetMicros)))")
    }

    private func tile(_ title: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(.system(.headline, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func table(_ kinds: [(key: String, value: UsageSummary.Bucket)]) -> some View {
        VStack(spacing: 0) {
            row(String(localized: "Kind"), String(localized: "Calls"), String(localized: "Hit"), "tok/s", String(localized: "Cost")).font(.caption).foregroundStyle(.secondary)
            ForEach(kinds, id: \.key) { kind, bucket in
                Divider()
                let idle = bucket.costMicros == 0
                row(
                    kind, "\(bucket.calls)",
                    idle ? "—" : UsageFormat.percent(bucket.hitRate),
                    idle ? "—" : bucket.speedP50.map { String(format: "%.0f", $0) } ?? "—",
                    idle ? "—" : UsageFormat.cost(bucket.costMicros)
                )
                .font(.subheadline)
            }
        }
        .padding(Spacing.m)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }

    private func row(_ kind: String, _ calls: String, _ hit: String, _ speed: String, _ cost: String) -> some View {
        HStack {
            Text(verbatim: kind).frame(maxWidth: .infinity, alignment: .leading)
            Group {
                Text(verbatim: calls).frame(width: 44, alignment: .trailing)
                Text(verbatim: hit).frame(width: 48, alignment: .trailing)
                Text(verbatim: speed).frame(width: 48, alignment: .trailing)
                Text(verbatim: cost).frame(width: 72, alignment: .trailing)
            }
            .monospacedDigit()
        }
        .padding(.vertical, 6)
    }
}

final class UsageSummaryViewController: UIHostingController<UsageSummaryView> {
    init() {
        super.init(rootView: UsageSummaryView())
        title = String(localized: "Usage")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
