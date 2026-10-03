import AppKit
import Foundation

// Synthetic input for review and recognition testing; contains no real person, merchant or transaction.
let destination = URL(filePath: CommandLine.arguments.dropFirst().first ?? "docs/release/reviewer-fixtures/receipt.png")
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 900, pixelsHigh: 1200, bitsPerSample: 8,
                              samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                              bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
NSColor.white.setFill()
NSBezierPath(rect: NSRect(x: 0, y: 0, width: 900, height: 1200)).fill()
let lines = [
    "DEMO MARKET", "FICTIONAL REVIEW SAMPLE", "NOT A REAL PURCHASE", "",
    "Receipt: REVIEW-001", "Date: 2026-11-02 12:30", "Currency: JPY", "",
    "Tea                     400", "Sandwich                650", "Dessert                 600",
    "---------------------------", "TOTAL                  1650", "", "Paid by: Reviewer",
    "Split: Reviewer + Sam", "", "Amounts include tax.", "No payment was made.",
]
for (index, line) in lines.enumerated() {
    let font = NSFont.monospacedSystemFont(ofSize: index < 3 ? 30 : 28, weight: index == 0 || line.hasPrefix("TOTAL") ? .bold : .regular)
    (line as NSString).draw(at: NSPoint(x: 70, y: 1100 - index * 50), withAttributes: [.font: font, .foregroundColor: NSColor.black])
}
NSGraphicsContext.restoreGraphicsState()
try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
try bitmap.representation(using: .png, properties: [:])!.write(to: destination)
print("Created fictional receipt: \(destination.path)")
