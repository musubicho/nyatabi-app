import Charts
import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

struct LedgerStatsView: View {
    var stats: LedgerStats?

    var body: some View {
        if let stats {
            let categoryTotal = sum(stats.categories.map(\.total), stats.currency)
            let personScale = Double(stats.people.map(\.total.minor).max() ?? 0)
            let categoryScale = Double(stats.categories.first?.total.minor ?? 0)
            List {
                Group {
                    if !stats.missingRates.isEmpty {
                        Label("缺少 \(stats.missingRates.joined(separator: "、")) 汇率，未计入", systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    Section {
                        ForEach(stats.people, id: \.participantId) { person in
                            StatsRow(title: person.name, shared: person.shared, personal: person.personal, total: person.total,
                                     bar: [(Double(person.shared.minor), .accentColor), (Double(person.personal.minor), .accentColor.opacity(0.35))],
                                     scale: personScale)
                        }
                        StatsRow(title: "合计", shared: sum(stats.people.map(\.shared), stats.currency),
                                 personal: sum(stats.people.map(\.personal), stats.currency),
                                 total: sum(stats.people.map(\.total), stats.currency))
                            .fontWeight(.semibold)
                    } header: {
                        Text("每人总花费")
                    } footer: {
                        Text("共同 = 多人分摊中自己的份额（深色）；个人 = 只有自己参与的消费（浅色）。")
                    }
                    Section("分类") {
                        if categoryTotal.minor > 0 {
                            CategoryDonut(categories: stats.categories, total: categoryTotal)
                        }
                        ForEach(stats.categories, id: \.name) { category in
                            let color = Color(uiColor: CategoryStyle.color(for: category.name))
                            StatsRow(title: category.name, shared: category.shared, personal: category.personal, total: category.total,
                                     bar: [(Double(category.total.minor), color)], scale: categoryScale,
                                     category: category.name,
                                     share: categoryTotal.minor > 0 ? Double(category.total.minor) / Double(categoryTotal.minor) : nil)
                        }
                    }
                }
                .listRowBackground(Color.cardBackground)
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(Spacing.l)
            .scrollContentBackground(.hidden)
            .background(Color.pageBackground)
        } else {
            ProgressView()
        }
    }

    private func sum(_ values: [Money], _ currency: String) -> Money {
        Money(minor: values.reduce(0) { $0 + $1.minor }, currency: currency)
    }
}

private struct CategoryDonut: View {
    var categories: [LedgerStats.Category]
    var total: Money

    private var slices: [(name: String, value: Double)] {
        let positive = categories.filter { $0.total.minor > 0 }.map { ($0.name, Double($0.total.minor)) }
        guard positive.count > 6 else { return positive }
        return Array(positive.prefix(5)) + [("其他", positive.dropFirst(5).reduce(0) { $0 + $1.1 })]
    }

    var body: some View {
        Chart(Array(slices.enumerated()), id: \.offset) { _, slice in
            SectorMark(angle: .value("金额", slice.value), innerRadius: .ratio(0.64), angularInset: 1.5)
                .cornerRadius(4)
                .foregroundStyle(Color(uiColor: CategoryStyle.color(for: slice.name)))
        }
        .chartBackground { proxy in
            GeometryReader { geo in
                if let plot = proxy.plotFrame {
                    let frame = geo[plot]
                    VStack(spacing: 2) {
                        Text("总花费")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text(total.formatted)
                            .font(.system(.title3, design: .rounded, weight: .semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
                    .frame(width: min(frame.width, frame.height) * 0.52)
                    .position(x: frame.midX, y: frame.midY)
                }
            }
        }
        .frame(height: 200)
        .padding(.vertical, Spacing.s)
    }
}

private struct StatsRow: View {
    var title: String
    var shared: Money
    var personal: Money
    var total: Money
    var bar: [(value: Double, color: Color)] = []
    var scale: Double = 0
    var category: String?
    var share: Double?

    var body: some View {
        HStack(spacing: Spacing.m) {
            if let category {
                let color = Color(uiColor: CategoryStyle.color(for: category))
                Image(systemName: CategoryStyle.symbol(for: category))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(color)
                    .frame(width: 32, height: 32)
                    .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
            }
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                    Spacer()
                    Text(total.formatted)
                        .font(.system(.body, design: .rounded, weight: .semibold))
                        .monospacedDigit()
                }
                HStack(alignment: .firstTextBaseline) {
                    Text("共同 \(shared.formatted) · 个人 \(personal.formatted)")
                    Spacer()
                    if let share {
                        Text(share, format: .percent.precision(.fractionLength(0)))
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                if scale > 0 {
                    ShareBar(segments: bar, scale: scale)
                        .padding(.top, 2)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ShareBar: View {
    var segments: [(value: Double, color: Color)]
    var scale: Double

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(segments.indices, id: \.self) { index in
                    segments[index].color
                        .frame(width: geo.size.width * max(segments[index].value, 0) / scale)
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 6)
        .background(.quaternary, in: Capsule())
    }
}

final class LedgerStatsViewController: UIHostingController<LedgerStatsView> {
    private var observation: AnyDatabaseCancellable?

    init(ledgerId: EntityID) {
        super.init(rootView: LedgerStatsView())
        title = "统计"
        navigationItem.largeTitleDisplayMode = .never
        let store = AppServices.store
        observation = store.observeStats(ledgerId: ledgerId).start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] stats in
            self?.rootView.stats = stats
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
