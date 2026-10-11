import LedgerDomain
import UIKit

extension RecapRenderer {
    func drawOpening(_ ink: RecapInk, time: TimeInterval) {
        drawSketch(ink, alpha: CGFloat.ease(CGFloat(time / 0.6)))
        let rise = { (delay: TimeInterval) in CGFloat.ease(CGFloat((time - delay) / 0.45)) }
        let art = CGFloat.pop(CGFloat(time / 0.5))
        let artSize: CGFloat = portrait ? 190 : 170
        let artRect = portrait ? CGRect(x: canvas.width / 2 - artSize / 2, y: 120, width: artSize, height: artSize)
            : CGRect(x: 70, y: canvas.height / 2 - artSize / 2, width: artSize, height: artSize)
        if let image = UIImage(named: "state-footprint") {
            ink.transformed(around: CGPoint(x: artRect.midX, y: artRect.maxY), scale: max(0.01, art)) { image.draw(in: artRect) }
        }
        let textX: CGFloat = portrait ? 24 : artRect.maxX + 36
        let textWidth = canvas.width - textX - 24
        let label = "\(Brand.name) · \(String(localized: "Trip Recap"))"
        let titleFont = fitted(trip.title, size: portrait ? 44 : 40, width: textWidth, kern: -1, ink: ink)
        let range = "\(dateRange) · \(String(localized: "\(trip.days.count) days"))"
        let lines: [(String, UIFont, UIColor, CGFloat, CGFloat)] = [
            (label, RecapInk.font(13, .bold), .kin, 4, 0),
            (trip.title, titleFont, RecapInk.ink, -1, 26),
            (range, RecapInk.font(16, .regular), RecapInk.secondary, 0, titleFont.lineHeight + 34),
        ]
        let top: CGFloat = portrait ? artRect.maxY + 14 : canvas.height / 2 - 52
        for (index, line) in lines.enumerated() {
            let shown = rise(0.2 + Double(index) * 0.12)
            let width = ink.measure(line.0, line.1, kern: line.3, width: textWidth).width
            let x = portrait ? canvas.width / 2 - width / 2 : textX
            ink.faded(shown) {
                ink.text(line.0, line.1, line.2, at: CGPoint(x: x, y: top + line.4 + (1 - shown) * 14), kern: line.3, width: textWidth)
            }
        }
    }

    private var dateRange: String {
        guard let first = trip.points.first?.at, let last = trip.points.last?.at else { return "" }
        return (first..<max(first, last)).formatted(Date.IntervalFormatStyle(date: .abbreviated, time: .omitted, timeZone: trip.timeZone))
    }

    private func fitted(_ text: String, size: CGFloat, width: CGFloat, kern: CGFloat = 0, ink: RecapInk) -> UIFont {
        var size = size
        while size > 16, ink.measure(text, RecapInk.font(size, .heavy), kern: kern).width > width - 2 { size -= 2 }
        return RecapInk.font(size, .heavy)
    }

    private func drawSketch(_ ink: RecapInk, alpha: CGFloat) {
        guard trip.points.count > 1 else { return }
        let latitudes = trip.points.map(\.latitude), longitudes = trip.points.map(\.longitude)
        guard let minX = longitudes.min(), let maxX = longitudes.max(), let minY = latitudes.min(), let maxY = latitudes.max() else { return }
        let box = CGRect(origin: .zero, size: canvas).insetBy(dx: 40, dy: 60)
        let scale = min(box.width / max(maxX - minX, 0.000_1), box.height / max(maxY - minY, 0.000_1))
        let path = UIBezierPath()
        for segment in trip.segments {
            for (offset, index) in segment.enumerated() {
                let point = CGPoint(x: box.midX + (trip.points[index].longitude - (minX + maxX) / 2) * scale,
                                    y: box.midY - (trip.points[index].latitude - (minY + maxY) / 2) * scale)
                if offset == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
        path.lineWidth = 5
        path.lineCapStyle = .round
        path.setLineDash([2, 9], count: 2, phase: 0)
        ink.color(.kin).withAlphaComponent(0.22 * alpha).setStroke()
        path.stroke()
    }

    func drawEnding(_ ink: RecapInk, time: TimeInterval) {
        let summary = materials.summary
        let rise = { (delay: TimeInterval) in CGFloat.ease(CGFloat((time - delay) / 0.4)) }
        let x: CGFloat = 24, width = canvas.width - 48
        ink.faded(rise(0)) {
            ink.text(String(localized: "This Trip").uppercased(with: .current), RecapInk.font(13, .heavy), .kin, at: CGPoint(x: x, y: portrait ? 56 : 28), kern: 3)
            ink.text(trip.title, fitted(trip.title, size: 32, width: width - 110, ink: ink), RecapInk.ink, at: CGPoint(x: x, y: portrait ? 74 : 46), width: width - 110)
        }
        let money = options.showsAmounts ? summary.total : nil
        var cells = [(TrailTrip.distance(trip.meters), String(localized: "Distance")), ("\(trip.checkIns.count)", String(localized: "Cities"))]
        if let money {
            cells.append((money.narrow, String(localized: "Spent in total")))
            if let each = summary.perPerson { cells.append((each.narrow, String(localized: "Per person"))) }
        } else {
            cells.append(("\(trip.days.count)", String(localized: "Days")))
        }
        cells.append(("\(board.chapters.reduce(0) { $0 + $1.stops.count })", String(localized: "Stops")))
        cells = Array(cells.prefix(4))
        let columns = portrait ? 2 : 4, gap: CGFloat = 10
        let cellWidth = (width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let gridTop: CGFloat = portrait ? 130 : 100
        for (index, cell) in cells.enumerated() {
            let rect = CGRect(x: x + CGFloat(index % columns) * (cellWidth + gap), y: gridTop + CGFloat(index / columns) * (76 + gap), width: cellWidth, height: 76)
            let shown = rise(0.15 + Double(index) * 0.1)
            ink.faded(shown) {
                ink.card(rect.offsetBy(dx: 0, dy: (1 - shown) * 12), radius: 16)
                let font = fitted(cell.0, size: cell.0.count > 6 ? 26 : 30, width: cellWidth - 28, ink: ink)
                ink.text(cell.0, font, RecapInk.ink, at: CGPoint(x: rect.minX + 14, y: rect.minY + 12 + (1 - shown) * 12), width: cellWidth - 28)
                ink.text(cell.1, RecapInk.font(13, .regular, rounded: false), RecapInk.secondary, at: CGPoint(x: rect.minX + 14, y: rect.minY + 50 + (1 - shown) * 12))
            }
        }
        let rows = CGFloat((cells.count + columns - 1) / columns)
        if money != nil { drawHighlights(ink, top: gridTop + rows * (76 + gap), x: x, width: width, shown: rise(0.6)) }
        let stamp = CGFloat.ease(CGFloat((time - 1.3) / 0.25))
        guard stamp > 0 else { return }
        let center = CGPoint(x: canvas.width - 30 - 38, y: (portrait ? 46 : 18) + 38)
        ink.faded(min(1, stamp * 1.4) * 0.9) {
            ink.transformed(around: center, scale: 2.4 - 1.4 * stamp, rotation: -12 * .pi / 180) {
                let ring = UIBezierPath(ovalIn: CGRect(x: center.x - 36, y: center.y - 36, width: 72, height: 72))
                ring.lineWidth = 4
                ink.color(.accent).setStroke()
                ring.stroke()
                let font = UIFont(name: "HiraMinProN-W6", size: 36) ?? RecapInk.font(36, .heavy, rounded: false)
                let size = ink.measure(SettledStamp.glyph, font)
                ink.text(SettledStamp.glyph, font, .accent, at: CGPoint(x: center.x - size.width / 2, y: center.y - font.lineHeight / 2))
            }
        }
    }

    private func drawHighlights(_ ink: RecapInk, top: CGFloat, x: CGFloat, width: CGFloat, shown: CGFloat) {
        let summary = materials.summary
        var rows: [(String, String)] = []
        if let priciest = summary.priciest { rows.append((String(localized: "Priciest"), "\(priciest.title) \(priciest.amount.narrow)")) }
        if let category = summary.topCategory {
            rows.append((String(localized: "Spent most on"), "\(CategoryPresets.displayName(for: category.id) ?? category.id) · \(Int((category.share * 100).rounded()))%"))
        }
        guard !rows.isEmpty else { return }
        let height = CGFloat(rows.count) * 26 + (summary.topCategory == nil ? 20 : 36)
        let rect = CGRect(x: x, y: top + (1 - shown) * 12, width: width, height: height)
        ink.faded(shown) {
            ink.card(rect, radius: 16)
            for (index, row) in rows.enumerated() {
                let y = rect.minY + 14 + CGFloat(index) * 26
                let valueFont = RecapInk.font(15, .bold)
                let labelWidth = ink.measure(row.0, RecapInk.font(14, .regular, rounded: false)).width
                let valueWidth = min(ink.measure(row.1, valueFont).width, rect.width - 28 - labelWidth - 12)
                ink.text(row.0, RecapInk.font(14, .regular, rounded: false), RecapInk.secondary, at: CGPoint(x: rect.minX + 14, y: y + 1))
                ink.text(row.1, valueFont, RecapInk.ink, at: CGPoint(x: rect.maxX - 14 - valueWidth, y: y), width: valueWidth)
            }
            guard let share = summary.topCategory?.share else { return }
            let bar = CGRect(x: rect.minX + 14, y: rect.maxY - 22, width: rect.width - 28, height: 8)
            ink.card(bar, radius: 4, color: UIColor.kin.withAlphaComponent(0.14))
            ink.card(CGRect(x: bar.minX, y: bar.minY, width: bar.width * CGFloat(share) * shown, height: 8), radius: 4, color: .kin)
        }
    }
}

private extension Money {
    var narrow: String {
        decimal.formatted(.currency(code: currency).presentation(.narrow).precision(.fractionLength(exponent)))
    }
}
