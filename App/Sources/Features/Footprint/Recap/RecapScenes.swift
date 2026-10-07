import LedgerDomain
import UIKit

extension RecapRenderer {
    func drawChapterTitle(_ chapter: Int, cue: RecapCue, time: TimeInterval, ink: RecapInk) {
        let item = board.chapters[chapter]
        let appear = CGFloat.ease(CGFloat((time - spans[chapter].start) / 0.45))
        let days = item.days.lowerBound + 1, last = item.days.upperBound + 1
        let label = (days == last ? String(localized: "Day \(days)") : String(localized: "Days \(days)–\(last)")).uppercased(with: .current)
        let date = trip.dayTitle(trip.days[item.days.lowerBound])
        if portrait {
            let colors = [UIColor.pageBackground.withAlphaComponent(0.94), UIColor.pageBackground.withAlphaComponent(0)].map { ink.color($0).cgColor }
            if let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0.55, 1]) {
                ink.context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 200), options: [])
            }
            let names = item.stops.prefix(3).indices.map { materials.names[chapter][$0] }
            let route = (names.isEmpty ? [] : [names.joined(separator: " → ")]) + [TrailTrip.distance(item.meters)]
            ink.faded(appear) {
                ink.transformed(around: .zero, offset: CGPoint(x: (1 - appear) * -24, y: 0)) {
                    ink.text(label, RecapInk.font(13, .heavy), .kin, at: CGPoint(x: 24, y: 44), kern: 3)
                    ink.text(date, RecapInk.font(30, .heavy), RecapInk.ink, at: CGPoint(x: 24, y: 62), width: canvas.width - 150)
                    ink.text(route.joined(separator: " · "), RecapInk.font(14, .regular), RecapInk.secondary, at: CGPoint(x: 24, y: 102), width: canvas.width - 48)
                }
            }
            return
        }
        let panel = CGRect(x: area.maxX, y: 0, width: canvas.width - area.maxX, height: canvas.height)
        ink.card(panel, radius: 0)
        let x = panel.minX + 18, width = panel.width - 36
        ink.faded(appear) {
            ink.text(label, RecapInk.font(11, .heavy), .kin, at: CGPoint(x: x, y: 22), kern: 3)
            ink.text(date, RecapInk.font(22, .heavy), RecapInk.ink, at: CGPoint(x: x, y: 38), width: width)
            let stops = String(localized: "\(item.stops.count) stops")
            ink.text("\(TrailTrip.distance(item.meters)) · \(stops)", RecapInk.font(12, .regular), RecapInk.secondary, at: CGPoint(x: x, y: 68), width: width)
        }
        let reached = reached(chapter, cue: cue)
        for (index, stop) in item.stops.enumerated() {
            let y = 100 + CGFloat(index) * 24
            let current = index == reached - 1
            let color = current ? RecapInk.ink : index < reached ? RecapInk.secondary : RecapInk.faint
            let font = RecapInk.font(13, current ? .bold : .regular, rounded: false)
            let amount = options.showsAmounts ? biggest(stop)?.amount : nil
            let amountWidth = amount.map { ink.measure($0, RecapInk.font(13, .semibold)).width + 8 } ?? 0
            ink.faded(appear) {
                ink.text("\(trip.clock(stop.stay.start)) \(materials.names[chapter][index])", font, color, at: CGPoint(x: x, y: y), width: width - amountWidth)
                if let amount {
                    ink.text(amount, RecapInk.font(13, .semibold), color, at: CGPoint(x: x + width - amountWidth + 8, y: y))
                }
            }
        }
    }

    func biggest(_ stop: RecapStop) -> TrailExpense? {
        stop.expenses.map { trip.expenses[$0] }.max { $0.value < $1.value }
    }

    func drawStopCallouts(_ chapter: Int, cue: RecapCue, time: TimeInterval, camera: (center: CGPoint, zoom: CGFloat), ink: RecapInk) {
        if case .settle = cue.beat { return }
        let index = reached(chapter, cue: cue) - 1
        guard index >= 0, let units = units(chapter),
              let since = board.cues.first(where: { $0.beat == .stop(chapter: chapter, stop: index) })?.start else { return }
        let stop = board.chapters[chapter].stops[index]
        let point = screen(unit(Double(stop.stay.points.lowerBound), units), camera: camera)
        let text = "\(materials.names[chapter][index]) · \(trip.clock(stop.stay.start))"
        let font = RecapInk.font(13, .semibold, rounded: false)
        let size = ink.measure(text, font, width: 200)
        let pillWidth = size.width + 24
        let flip = point.x + 14 + pillWidth > area.maxX - 12
        let pillX = min(max(flip ? point.x - 14 - pillWidth : point.x + 14, area.minX + 12), area.maxX - 12 - pillWidth)
        let pill = CGRect(x: pillX, y: point.y - 15, width: pillWidth, height: 30)
        let pop = CGFloat.pop(CGFloat((time - since) / 0.35))
        ink.transformed(around: CGPoint(x: flip ? pill.maxX : pill.minX, y: pill.midY), scale: max(0.01, pop)) {
            ink.card(pill, radius: 15, shadow: 14)
            ink.text(text, font, RecapInk.ink, at: CGPoint(x: pill.minX + 12, y: pill.minY + 7), width: 200)
        }
        guard let expense = biggest(stop) else { return }
        let titleFont = RecapInk.font(13, .semibold, rounded: false), amountFont = RecapInk.font(15, .heavy)
        let textWidth = min(170, max(ink.measure(expense.title, titleFont).width, options.showsAmounts ? ink.measure(expense.amount, amountFont).width : 0))
        let bubble = CGSize(width: 8 + 30 + 8 + textWidth + 12, height: options.showsAmounts ? 46 : 38)
        let x = min(max(point.x - bubble.width / 2, area.minX + 12), area.maxX - 12 - bubble.width)
        let rect = CGRect(x: x, y: point.y - 26 - bubble.height, width: bubble.width, height: bubble.height)
        let bubblePop = CGFloat.pop(CGFloat((time - since - 0.12) / 0.35))
        ink.transformed(around: CGPoint(x: rect.midX, y: rect.maxY), scale: max(0.01, bubblePop)) {
            ink.card(rect, radius: 14, shadow: 18)
            ink.tile(CategoryStyle.symbol(for: expense.category, merchant: expense.title), CategoryStyle.color(for: expense.category),
                     in: CGRect(x: rect.minX + 8, y: rect.midY - 15, width: 30, height: 30))
            let textX = rect.minX + 46
            if options.showsAmounts {
                ink.text(expense.title, titleFont, RecapInk.ink, at: CGPoint(x: textX, y: rect.minY + 6), width: textWidth)
                ink.text(expense.amount, amountFont, RecapInk.ink, at: CGPoint(x: textX, y: rect.minY + 23), width: textWidth)
            } else {
                ink.text(expense.title, titleFont, RecapInk.ink, at: CGPoint(x: textX, y: rect.midY - 9), width: textWidth)
            }
        }
    }

    func drawPhoto(_ chapter: Int, stop index: Int, cue: RecapCue, time: TimeInterval, ink: RecapInk) {
        let stop = board.chapters[chapter].stops[index]
        guard let id = stop.photo, let photo = materials.photos[id] else { return }
        let t = time - cue.start
        let enter = CGFloat.ease(CGFloat(t / 0.3)), leave = 1 - CGFloat.ease(CGFloat((t - cue.duration + 0.25) / 0.25))
        let dim = portrait ? CGRect(origin: .zero, size: canvas) : area
        ink.faded(min(enter, leave)) {
            ink.card(dim, radius: 0, color: RecapInk.ink.withAlphaComponent(0.28))
        }
        let width: CGFloat = portrait ? 280 : 250, photoHeight: CGFloat = portrait ? 300 : 210
        let card = CGRect(x: area.midX - width / 2, y: area.midY - (photoHeight + 66) / 2 - (portrait ? 20 : 0), width: width, height: photoHeight + 66)
        let caption = "\(trip.dayTitle(trip.days[trip.dayIndex(of: stop.stay.points.lowerBound)])) · \(trip.clock(stop.stay.start))"
        ink.faded(leave) {
            ink.transformed(around: CGPoint(x: card.midX, y: card.midY), scale: 0.92 + 0.08 * enter, rotation: -3 * .pi / 180 * enter,
                            offset: CGPoint(x: 0, y: (1 - enter) * 80)) {
                ink.card(card, radius: 6, shadow: 40)
                ink.image(photo, fill: CGRect(x: card.minX + 12, y: card.minY + 12, width: width - 24, height: photoHeight), radius: 3)
                let captionFont = RecapInk.font(13, .regular)
                let captionWidth = ink.measure(caption, captionFont).width
                ink.text(materials.names[chapter][index], RecapInk.font(15, .bold, rounded: false), RecapInk.ink,
                         at: CGPoint(x: card.minX + 14, y: card.maxY - 38), width: width - captionWidth - 36)
                ink.text(caption, captionFont, RecapInk.secondary, at: CGPoint(x: card.maxX - 14 - captionWidth, y: card.maxY - 36))
            }
        }
    }
}
