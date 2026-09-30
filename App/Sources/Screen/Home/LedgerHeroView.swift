import LedgerDomain
import SwiftUI

struct LedgerHeroView: View {
    var row: LedgerHomeRow
    var day: TripDay?
    var stage: TripStage?
    var next: Plan?
    var onScan: (ReceiptSource) -> Void
    var onWrite: () -> Void
    var onOpen: () -> Void = {}
    var onNavigate: (Plan) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            HStack(alignment: .top, spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(caption).font(.custom("Hiragino Mincho ProN", size: 13).weight(.heavy)).foregroundStyle(Color.accentColor)
                    Text(row.ledger.name).font(.title2.weight(.bold)).lineLimit(2)
                    Text(meta).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 92)
            }
            if case .upcoming = stage, let start = row.ledger.startsOn, let end = row.ledger.endsOn {
                checklist(TripProgress(plans: row.plans, startsOn: start, endsOn: end))
                HStack(spacing: Spacing.s) {
                    faces
                    Spacer(minLength: Spacing.s)
                    Button("打开行程", action: onOpen)
                        .buttonStyle(.plain).font(.subheadline.weight(.semibold)).foregroundStyle(Color.pageBackground)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Color.accentColor, in: Capsule())
                }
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
        } else if let last = row.lastMerchant, let at = row.lastAt {
            Text("最近一笔：\(last) · \(at.formatted(.relative(presentation: .named).locale(Locale(identifier: "zh-Hans"))))")
                .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
        }
        HStack(alignment: .center, spacing: Spacing.l) {
            stat("今天", row.today.formatted, detail: row.todayCount > 0 ? "\(row.todayCount) 笔" : nil, tint: .primary)
            Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1, height: 36)
            stat(balanceLabel, balanceAmount, detail: nil, tint: balanceTint)
        }
        .padding(.top, Spacing.m)
        .overlay(alignment: .top) { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1) }
        HStack(spacing: Spacing.s) {
            faces
            Spacer(minLength: Spacing.s)
            if !row.isReadOnly {
                Button("记一笔", action: onWrite)
                    .buttonStyle(.plain).font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                Menu {
                    Button("拍照", systemImage: "camera") { onScan(.camera) }
                    Button("照片图库", systemImage: "photo.on.rectangle") { onScan(.library) }
                } label: {
                    Label("拍小票", systemImage: "camera.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Color.pageBackground)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Color.accentColor, in: Capsule())
                } primaryAction: { onScan(.camera) }
            }
        }
    }

    private func checklist(_ progress: TripProgress) -> some View {
        Grid(horizontalSpacing: Spacing.s, verticalSpacing: Spacing.s) {
            GridRow {
                status("框架", "已定", tint: .matcha)
                status("想去", "\(progress.ideas) 项", tint: .primary)
            }
            GridRow {
                status("机票 · 酒店", progress.unbooked == 0 ? "已订" : "\(progress.unbooked) 项未订", tint: progress.unbooked == 0 ? .matcha : .accentColor)
                status("每天安排", "\(progress.scheduledDays) / \(progress.totalDays) 天", tint: .primary)
            }
        }
    }

    private func status(_ label: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(tint).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Spacing.m).padding(.vertical, Spacing.s + 2)
        .background(Color.pageBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func upNext(_ plan: Plan) -> some View {
        HStack(spacing: Spacing.m) {
            PlanTile(kind: plan.kind)
            VStack(alignment: .leading, spacing: 2) {
                Text("接下来 · \(plan.startTime ?? "")").font(.caption).foregroundStyle(.secondary)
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
                .accessibilityLabel("导航到\(plan.title)")
            }
        }
        .padding(Spacing.m)
        .background(Color.pageBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private static let overhang: CGFloat = 34

    private var caption: String {
        if case .upcoming(let days) = stage { return "出发前 · 还有 \(days) 天" }
        guard let day else { return "最近" }
        return "第\(Self.kanji(day.index))日 · 全\(Self.kanji(day.count))日"
    }

    private var meta: String {
        var parts = ["\(row.members) 人"]
        if let start = row.ledger.startsOn, let end = row.ledger.endsOn { parts.append("\(Self.monthDay(start)) – \(Self.monthDay(end))") }
        parts.append("结算 \(row.ledger.settlementCurrency)")
        return parts.joined(separator: " · ")
    }

    private var balanceLabel: String {
        switch row.tone {
        case .owe: "你应付"
        case .receive: "你应收"
        case .warning: "余额"
        case .neutral: "余额"
        }
    }

    private var balanceAmount: String {
        switch row.tone {
        case .owe, .receive: row.net.map { Money(minor: abs($0.minor), currency: $0.currency).formatted } ?? ""
        case .warning, .neutral: row.status
        }
    }

    private var balanceTint: Color {
        switch row.tone {
        case .owe: .accentColor
        case .receive: .matcha
        case .warning: .orange
        case .neutral: .secondary
        }
    }

    private func stat(_ label: String, _ value: String, detail: String?, tint: Color) -> some View {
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

    static func kanji(_ number: Int) -> String {
        let digits = ["〇", "一", "二", "三", "四", "五", "六", "七", "八", "九"]
        switch number {
        case 0..<10: return digits[number]
        case 10: return "十"
        case 11..<20: return "十" + digits[number % 10]
        case 20..<100: return digits[number / 10] + "十" + (number % 10 == 0 ? "" : digits[number % 10])
        default: return "\(number)"
        }
    }

    private static func monthDay(_ day: String) -> String {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        return parts.count == 3 ? "\(parts[1])月\(parts[2])日" : day
    }
}
