import SwiftUI

struct FootprintBeat: View {
    var animated: Bool
    var size: CGSize
    var horizon: CGFloat

    @State private var card = false
    @State private var drawn: CGFloat = 0
    @State private var pinned = 0
    @State private var summary = false

    private let route: [CGPoint] = [
        CGPoint(x: 0.08, y: 0.86), CGPoint(x: 0.2, y: 0.72), CGPoint(x: 0.24, y: 0.52), CGPoint(x: 0.38, y: 0.42),
        CGPoint(x: 0.5, y: 0.58), CGPoint(x: 0.62, y: 0.74), CGPoint(x: 0.72, y: 0.6), CGPoint(x: 0.78, y: 0.42), CGPoint(x: 0.9, y: 0.36),
    ]
    private let pins: [(vertex: Int, symbol: String, amount: Int)] = [(2, "fork.knife", 2800), (5, "ticket", 1600), (7, "cup.and.saucer.fill", 1900)]

    var body: some View {
        let unit = size.width / 390
        let mapSize = CGSize(width: 290 * unit, height: 150 * unit)
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    streets(mapSize)
                    trail(mapSize).trim(from: 0, to: drawn)
                        .stroke(Color.kin.opacity(0.25), style: StrokeStyle(lineWidth: 12, lineCap: .round, lineJoin: .round))
                    trail(mapSize).trim(from: 0, to: drawn)
                        .stroke(Color.kin, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                    ForEach(pins.indices, id: \.self) { index in
                        let point = location(pins[index].vertex, in: mapSize)
                        Circle().fill(Color.cardBackground).frame(width: 10, height: 10)
                            .overlay(Circle().strokeBorder(Color.kin, lineWidth: 2.4))
                            .position(point)
                            .opacity(pinned > index ? 1 : 0)
                        chip(pins[index].symbol, pins[index].amount)
                            .scaleEffect(pinned > index ? 1 : 0.4, anchor: .bottom)
                            .opacity(pinned > index ? 1 : 0)
                            .position(x: point.x, y: point.y - 22 * unit)
                    }
                }
                .frame(width: mapSize.width, height: mapSize.height)
                .background(Color.pageBackground)
                HStack(spacing: Spacing.s) {
                    Image(systemName: "play.fill").font(.caption).foregroundStyle(Color.accentColor)
                    Text("Kyoto · Day 1").font(.footnote.weight(.semibold))
                    Spacer(minLength: 0)
                    Text("12.4 km · \(yen(6300))").font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                }
                .padding(.horizontal, Spacing.m)
                .padding(.vertical, Spacing.s + 2)
                .opacity(summary ? 1 : 0)
            }
            .frame(width: mapSize.width)
            .background(Color.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
            .scaleEffect(card ? 1 : 0.6)
            .opacity(card ? 1 : 0)
            .position(x: size.width / 2, y: horizon * 0.56)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .task {
            guard animated else {
                card = true
                drawn = 1
                pinned = pins.count
                summary = true
                return
            }
            withAnimation(.spring(duration: 0.5, bounce: 0.3).delay(0.3)) { card = true }
            try? await Task.sleep(for: .seconds(0.75))
            withAnimation(.easeInOut(duration: 1.8)) { drawn = 1 }
            for (index, pin) in pins.enumerated() {
                let previous = index == 0 ? 0 : fraction(pins[index - 1].vertex)
                try? await Task.sleep(for: .seconds(1.8 * (fraction(pin.vertex) - previous)))
                withAnimation(.spring(duration: 0.42, bounce: 0.5)) { pinned = index + 1 }
            }
            withAnimation(.easeOut(duration: 0.3)) { summary = true }
        }
    }

    private func location(_ vertex: Int, in size: CGSize) -> CGPoint {
        CGPoint(x: route[vertex].x * size.width, y: route[vertex].y * size.height)
    }

    private func fraction(_ vertex: Int) -> Double {
        let lengths = zip(route, route.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        return lengths.prefix(vertex).reduce(0, +) / lengths.reduce(0, +)
    }

    private func trail(_ size: CGSize) -> Path {
        Path { path in path.addLines(route.indices.map { location($0, in: size) }) }
    }

    private func streets(_ size: CGSize) -> some View {
        Path { path in
            for x in stride(from: 0.15, to: 1, by: 0.17) {
                path.move(to: CGPoint(x: x * size.width, y: 0))
                path.addLine(to: CGPoint(x: (x - 0.05) * size.width, y: size.height))
            }
            for y in stride(from: 0.2, to: 1, by: 0.22) {
                path.move(to: CGPoint(x: 0, y: y * size.height))
                path.addLine(to: CGPoint(x: size.width, y: (y + 0.04) * size.height))
            }
        }
        .stroke(Color.secondary.opacity(0.14), lineWidth: 3)
    }

    private func chip(_ symbol: String, _ amount: Int) -> some View {
        HStack(spacing: Spacing.xs) {
            MusubiIcon(symbol: symbol, size: 14, monochrome: true).foregroundStyle(Color.accentColor)
            Text(yen(amount)).font(.system(.caption, design: .rounded, weight: .semibold)).monospacedDigit()
        }
        .padding(.horizontal, Spacing.s).padding(.vertical, Spacing.xs)
        .background(Color.cardBackground, in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
        .fixedSize()
    }
}
