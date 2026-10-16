import LedgerDomain
import UIKit

extension FootprintShareCard {
    private static let bands: [(Double, Int)] = [(80, 0xF7F1EA), (200, 0xF1E8DA), (350, 0xEADDC8), (550, 0xE2D2B8), (.infinity, 0xD9C6A6)]

    func drawContours(_ ink: RecapInk, projection: ShareProjection) {
        guard let terrain else { return drawCoastline(ink, projection: projection) }
        ink.card(CGRect(origin: .zero, size: canvas), radius: 0, color: .pageBackground)
        let factor = max(1, terrain.width / 384)
        let width = terrain.width / factor, height = terrain.height / factor
        var grid = [Double](repeating: 0, count: width * height)
        for row in 0..<height {
            for column in 0..<width { grid[row * width + column] = max(0, terrain.values[row * factor * terrain.width + column * factor]) }
        }
        let place = { (column: Double, row: Double) in
            projection.point(unit: terrain.unit(column: column * Double(factor), row: row * Double(factor)))
        }
        drawTint(ink, grid: grid, width: width, height: height, frame: CGRect(origin: place(-0.5, -0.5), size: .zero)
            .union(CGRect(origin: place(Double(width) - 0.5, Double(height) - 0.5), size: .zero)))
        let low = grid.min() ?? 0, high = grid.max() ?? 0
        let interval = [10.0, 20, 40, 50, 100, 200, 400].first { (high - low) / $0 <= 24 } ?? 500
        let kin = ink.color(.kin)
        for level in stride(from: max(interval, (low / interval).rounded(.up) * interval), through: high, by: interval) {
            let path = UIBezierPath()
            for line in ContourTracer.lines(grid, width: width, height: height, level: level) {
                guard let first = line.first else { continue }
                path.move(to: place(first.x, first.y))
                line.dropFirst().forEach { path.addLine(to: place($0.x, $0.y)) }
            }
            let strong = Int((level / interval).rounded()).isMultiple(of: 5)
            stroke(path, kin.withAlphaComponent(strong ? 0.55 : 0.28), width: strong ? 0.9 : 0.5, ink: ink)
        }
        drawWater(ink, shapes: visibleShapes(projection), projection: projection)
    }

    private func drawTint(_ ink: RecapInk, grid: [Double], width: Int, height: Int, frame: CGRect) {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for (index, value) in grid.enumerated() {
            let hex = Self.bands.first { value < $0.0 }?.1 ?? 0xD9C6A6
            pixels[index * 4] = UInt8((hex >> 16) & 0xFF)
            pixels[index * 4 + 1] = UInt8((hex >> 8) & 0xFF)
            pixels[index * 4 + 2] = UInt8(hex & 0xFF)
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return }
        ink.context.saveGState()
        ink.context.interpolationQuality = .high
        UIImage(cgImage: image).draw(in: frame)
        ink.context.restoreGState()
    }
}
