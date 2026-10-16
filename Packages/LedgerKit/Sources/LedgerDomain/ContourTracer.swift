import CoreGraphics
import Foundation

public enum ContourTracer {
    public static func lines(_ grid: [Double], width: Int, height: Int, level: Double) -> [[CGPoint]] {
        guard width > 1, height > 1, grid.count == width * height else { return [] }
        let value = { (x: Int, y: Int) in grid[y * width + x] }
        var segments: [(CGPoint, CGPoint)] = []
        for y in 0..<(height - 1) {
            for x in 0..<(width - 1) {
                let corners = [(x, y), (x + 1, y), (x + 1, y + 1), (x, y + 1)]
                let heights = corners.map { value($0.0, $0.1) }
                let above = heights.map { $0 >= level }
                var crossings: [CGPoint] = []
                for edge in 0..<4 where above[edge] != above[(edge + 1) % 4] {
                    let from = corners[edge], to = corners[(edge + 1) % 4]
                    let start = heights[edge], end = heights[(edge + 1) % 4]
                    let t = (level - start) / (end - start)
                    crossings.append(CGPoint(x: Double(from.0) + t * Double(to.0 - from.0), y: Double(from.1) + t * Double(to.1 - from.1)))
                }
                if crossings.count == 2 {
                    segments.append((crossings[0], crossings[1]))
                } else if crossings.count == 4 {
                    let centre = heights.reduce(0, +) / 4 >= level
                    if centre == above[0] {
                        segments += [(crossings[0], crossings[1]), (crossings[2], crossings[3])]
                    } else {
                        segments += [(crossings[3], crossings[0]), (crossings[1], crossings[2])]
                    }
                }
            }
        }
        return join(segments)
    }

    private struct Key: Hashable {
        var x: Int64
        var y: Int64

        init(_ point: CGPoint) {
            x = Int64((point.x * 1_000_000).rounded())
            y = Int64((point.y * 1_000_000).rounded())
        }
    }

    private static func join(_ segments: [(CGPoint, CGPoint)]) -> [[CGPoint]] {
        var ends: [Key: [Int]] = [:]
        for (index, segment) in segments.enumerated() {
            ends[Key(segment.0), default: []].append(index)
            ends[Key(segment.1), default: []].append(index)
        }
        var used = Array(repeating: false, count: segments.count)
        var lines: [[CGPoint]] = []
        for start in segments.indices where !used[start] {
            used[start] = true
            var forward = [segments[start].1], backward = [segments[start].0]
            for growing in [true, false] {
                while true {
                    let tip = growing ? forward[forward.count - 1] : backward[backward.count - 1]
                    guard let next = ends[Key(tip)]?.first(where: { !used[$0] }) else { break }
                    used[next] = true
                    let segment = segments[next]
                    let other = Key(segment.0) == Key(tip) ? segment.1 : segment.0
                    if growing { forward.append(other) } else { backward.append(other) }
                }
            }
            lines.append(backward.reversed() + forward)
        }
        return lines
    }
}
