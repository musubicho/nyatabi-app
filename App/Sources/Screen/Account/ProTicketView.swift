import SwiftUI

struct ProTicketView: View {
    var title: String
    var unit: String?
    var subtitle: String?
    var credits = false
    var compact = false
    var balance: Int?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .largeTitle) private var numberSize: CGFloat = 56

    var body: some View {
        Ticket(stubTint: Color.kin.opacity(0.13)) {
            VStack(alignment: .leading, spacing: Spacing.m) {
                brand
                if dynamicTypeSize.isAccessibilitySize {
                    illustration.frame(maxWidth: .infinity)
                    heading
                } else {
                    HStack(spacing: Spacing.xs) {
                        heading
                        illustration
                    }
                }
            }
            .padding(.vertical, compact ? Spacing.l : Spacing.l + Spacing.xs)
            .padding(.leading, Spacing.l + Spacing.xs)
            .padding(.trailing, Spacing.m)
        } content: {
            Group {
                if compact && !dynamicTypeSize.isAccessibilitySize {
                    LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                              alignment: .leading, spacing: Spacing.m) {
                        ForEach(benefits) { benefit in
                            HStack(spacing: Spacing.s + 2) {
                                tile(benefit.symbol)
                                Text(benefit.short ?? benefit.title).font(.subheadline.weight(.semibold))
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: Spacing.l) {
                        ForEach(benefits) { benefit in
                            HStack(spacing: Spacing.m) {
                                tile(benefit.symbol)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(benefit.title).font(.subheadline.weight(.semibold))
                                    Text(benefit.detail).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                        if credits {
                            Text("无需订阅 Pro。加购只增加图片识别额度，不含会员权益。")
                                .font(.footnote).foregroundStyle(.secondary)
                                .padding(.top, Spacing.m)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .overlay(alignment: .top) { Rectangle().fill(Color.kin.opacity(0.12)).frame(height: 1) }
                        }
                    }
                }
            }
            .padding(.horizontal, Spacing.l + Spacing.xs)
            .padding(.top, Spacing.m + Spacing.xs)
            .padding(.bottom, Spacing.l + Spacing.xs)
        }
        .shadow(color: Color.kin.opacity(0.1), radius: 14, y: 8)
        .accessibilityIdentifier("pro-ticket")
    }

    private var brand: some View {
        HStack(spacing: Spacing.s) {
            Text("MUSUBICHO").font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(2)
            Text(credits ? "CREDIT" : "PRO").font(.system(size: 10, weight: .heavy, design: .rounded))
                .padding(.horizontal, 7).padding(.vertical, Spacing.xs)
                .background(Color.kin.opacity(0.14), in: Capsule())
        }
        .foregroundStyle(Color.kin)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(credits ? "Musubicho 识别额度" : "Musubicho Pro")
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if let unit {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xs + 2) {
                    Text(title).font(.system(size: numberSize, weight: .heavy, design: .rounded)).monospacedDigit()
                    Text(unit).font(.system(.title3, design: .rounded, weight: .heavy))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title + unit)
            } else {
                Text(title).font(.system(compact ? .title2 : .title, design: .rounded, weight: .heavy))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(title.replacingOccurrences(of: "\n", with: ""))
            }
            if let subtitle, !compact {
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let balance {
                Label {
                    Text("加购剩余 \(balance) 张").monospacedDigit()
                } icon: {
                    Image(systemName: "viewfinder").foregroundStyle(Color.kin)
                }
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, Spacing.m).padding(.vertical, Spacing.xs + 2)
                .background(Color.cardBackground, in: Capsule())
                .padding(.top, Spacing.xs)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var illustration: some View {
        Image("pro-cat").resizable().scaledToFit().frame(width: compact ? 108 : 132).rotationEffect(.degrees(-3))
            .accessibilityHidden(true)
    }

    private func tile(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color.kin)
            .frame(width: 32, height: 32)
            .background(Color.kin.opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
            .accessibilityHidden(true)
    }

    private var benefits: [Benefit] {
        credits ? [
            Benefit(symbol: "viewfinder", title: "小票、支付与预订截图", detail: "每张图片算一次识别"),
            Benefit(symbol: "clock", title: "单次购买，不自动续费", detail: "加购余额长期有效"),
            Benefit(symbol: "gift", title: "先用免费或订阅额度", detail: "用完再扣加购余额"),
        ] : [
            Benefit(symbol: "book.closed", title: "不限自建账本", detail: "日常、旅行，都有位置"),
            Benefit(symbol: "viewfinder", title: "每月 300 张云端识别", short: "每月 300 张识别", detail: "小票、支付与预订截图"),
            Benefit(symbol: "sparkles", title: "50 倍云端 AI 额度", short: "50 倍 AI 额度", detail: "让饭团多帮你一点"),
            Benefit(symbol: "tablecells", title: "Excel 账本导出", short: "Excel 导出", detail: "旅途结束，好好收好"),
        ]
    }
}

private struct Benefit: Identifiable {
    var symbol: String
    var title: String
    var short: String?
    var detail: String
    var id: String { title }
}

struct Ticket<Stub: View, Content: View>: View {
    var stubTint: Color = .clear
    var stroke: Color?
    var radius: CGFloat = 22
    @ViewBuilder var stub: Stub
    @ViewBuilder var content: Content
    @State private var cut: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            stub
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(stubTint)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cut = $0 }
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) {
                    DashedLine()
                        .stroke(Color.kin.opacity(0.25), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .frame(height: 1.5)
                        .padding(.horizontal, TicketShape.notch + Spacing.s)
                }
        }
        .background(Color.cardBackground)
        .clipShape(TicketShape(cut: cut, radius: radius))
        .overlay {
            if let stroke { TicketShape(cut: cut, radius: radius).stroke(stroke, lineWidth: 2) }
        }
    }
}

struct TicketShape: Shape {
    static let notch: CGFloat = 10
    var cut: CGFloat
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.height / 2)
        let n = Self.notch
        let y = min(max(cut, r + n), rect.maxY - r - n)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r, startAngle: .degrees(270), endAngle: .degrees(360), clockwise: false)
        path.addArc(center: CGPoint(x: rect.maxX, y: y), radius: n, startAngle: .degrees(270), endAngle: .degrees(90), clockwise: true)
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addArc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        path.addArc(center: CGPoint(x: rect.minX, y: y), radius: n, startAngle: .degrees(90), endAngle: .degrees(-90), clockwise: true)
        path.closeSubpath()
        return path
    }
}

private struct DashedLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}
