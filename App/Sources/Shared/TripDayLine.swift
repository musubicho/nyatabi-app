import LedgerDomain
import SwiftUI

struct KnotCord: View {
    var day: TripDay

    var body: some View {
        Canvas { context, size in
            let y = size.height / 2
            let inset: CGFloat = 9
            let width = size.width - inset * 2
            let x = { (index: Int) in inset + (day.count == 1 ? width / 2 : width * CGFloat(index - 1) / CGFloat(day.count - 1)) }
            let tied = min(day.index, day.count + 1)
            let today = tied > day.count ? size.width - inset : tied < 1 ? inset : x(tied)
            var base = Path()
            base.move(to: CGPoint(x: inset, y: y))
            base.addLine(to: CGPoint(x: size.width - inset, y: y))
            context.stroke(base, with: .color(.primary.opacity(0.1)), lineWidth: 3)
            for (offset, color) in [(-1.3, Color.accentColor), (1.3, Color.kin)] {
                var strand = Path()
                strand.move(to: CGPoint(x: inset, y: y + offset))
                strand.addLine(to: CGPoint(x: today, y: y + offset))
                context.stroke(strand, with: .color(color), lineWidth: 2.2)
            }
            if day.count <= 14 {
                for index in stride(from: 1, to: tied, by: 1) {
                    let center = CGPoint(x: x(index), y: y)
                    context.stroke(Path(ellipseIn: CGRect(x: center.x - 4.5, y: y - 4.5, width: 9, height: 9)), with: .color(.accentColor), lineWidth: 2)
                    context.stroke(Path(ellipseIn: CGRect(x: center.x - 2, y: y - 2, width: 4, height: 4)), with: .color(.kin), lineWidth: 1.6)
                }
                for index in stride(from: max(tied, 0) + 1, through: day.count, by: 1) {
                    let dot = Path(ellipseIn: CGRect(x: x(index) - 3.2, y: y - 3.2, width: 6.4, height: 6.4))
                    context.fill(dot, with: .color(.cardBackground))
                    context.stroke(dot, with: .color(.secondary.opacity(0.6)), lineWidth: 1.4)
                }
            } else {
                let end = Path(ellipseIn: CGRect(x: size.width - inset - 3.2, y: y - 3.2, width: 6.4, height: 6.4))
                context.fill(end, with: .color(.cardBackground))
                context.stroke(end, with: .color(.secondary.opacity(0.6)), lineWidth: 1.4)
            }
            guard (1...day.count).contains(tied) else { return }
            context.fill(Path(ellipseIn: CGRect(x: today - 9, y: y - 9, width: 18, height: 18)), with: .color(.accentColor))
            context.draw(Text(verbatim: "今").font(.custom("Hiragino Mincho ProN", size: 11).weight(.heavy)).foregroundStyle(Color.cardBackground),
                         at: CGPoint(x: today, y: y))
        }
        .accessibilityElement()
        .accessibilityLabel(day.index > day.count ? "\(day.count)-day trip, finished" : day.index < 1 ? "\(day.count)-day trip, not started" : "Day \(day.index) of \(day.count)")
    }
}
