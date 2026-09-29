import LedgerDomain
import SwiftUI

struct LedgerHeroView: View {
    var row: LedgerHomeRow
    var day: TripDay?
    var onScan: (ReceiptSource) -> Void
    var onWrite: () -> Void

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
            if let day {
                KnotCord(day: day).frame(height: 28)
            } else if let last = row.lastMerchant, let at = row.lastAt {
                Text("最近一笔：\(last) · \(at.formatted(.relative(presentation: .named).locale(Locale(identifier: "zh-Hans"))))")
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack(alignment: .firstTextBaseline, spacing: Spacing.l) {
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

    private static let overhang: CGFloat = 34

    private var caption: String {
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
