import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct RGBA {
    var r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat = 1

    init(hex: UInt32, alpha: CGFloat = 1) {
        r = CGFloat((hex >> 16) & 0xFF) / 255
        g = CGFloat((hex >> 8) & 0xFF) / 255
        b = CGFloat(hex & 0xFF) / 255
        a = alpha
    }

    var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    var composer: String { String(format: "extended-srgb:%.5f,%.5f,%.5f,1.00000", r, g, b) }
}

struct Look {
    var fill: RGBA
    var grid: RGBA?
}

struct Variant {
    var name: String
    var light: Look
    var dark: Look
    var outlined: Bool { light.grid != nil }
}

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let resources = root.appending(path: "App/Resources")
let source = resources.appending(path: "LedgerCat.icon")
let canvas = 1024
let catScale = 0.78
let outlineInIcon = 0.02 * Double(canvas)
let catPadding = 40

let variants = [
    Variant(name: "LedgerCatDebug",
            light: Look(fill: RGBA(hex: 0xF6EEDC), grid: RGBA(hex: 0x5A3E28, alpha: 0.2)),
            dark: Look(fill: RGBA(hex: 0x2E2420), grid: RGBA(hex: 0xFFECD6, alpha: 0.16))),
    Variant(name: "LedgerCatQA",
            light: Look(fill: RGBA(hex: 0xBFE3B4)),
            dark: Look(fill: RGBA(hex: 0x1E3A24))),
    Variant(name: "LedgerCatDev",
            light: Look(fill: RGBA(hex: 0xB9CFF0), grid: RGBA(hex: 0x1E3E78, alpha: 0.24)),
            dark: Look(fill: RGBA(hex: 0x1C2C48), grid: RGBA(hex: 0xC8DCFF, alpha: 0.2))),
]

func loadImage(_ url: URL) -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        fatalError("cannot read \(url.path)")
    }
    return image
}

func context(_ width: Int, _ height: Int) -> CGContext {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        fatalError("cannot create context")
    }
    return context
}

func write(_ image: CGImage, to url: URL) {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("cannot write \(url.path)")
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("cannot finalize \(url.path)") }
}

// The flag and scroll touch the source image edge; padding keeps the outline from being cut there.
func outlinedCat(_ cat: CGImage, color: RGBA) -> CGImage {
    let size = cat.width + catPadding * 2
    let radius = outlineInIcon / catScale
    let ctx = context(size, size)
    let rect = CGRect(x: catPadding, y: catPadding, width: cat.width, height: cat.height)
    let silhouette = context(size, size)
    silhouette.clip(to: rect, mask: cat)
    silhouette.setFillColor(color.cgColor)
    silhouette.fill(CGRect(x: 0, y: 0, width: size, height: size))
    guard let stamp = silhouette.makeImage() else { fatalError("cannot stamp") }
    for ring in [radius, radius * 0.66, radius * 0.33] {
        for step in 0..<96 {
            let angle = Double(step) / 96 * 2 * .pi
            ctx.draw(stamp, in: CGRect(x: ring * cos(angle), y: ring * sin(angle), width: Double(size), height: Double(size)))
        }
    }
    ctx.draw(cat, in: rect)
    guard let image = ctx.makeImage() else { fatalError("cannot render outline") }
    return image
}

func grid(_ color: RGBA) -> CGImage {
    let lines = context(canvas, canvas)
    lines.setFillColor(RGBA(hex: 0).cgColor)
    let cell = canvas / 8
    let line = 6
    for index in 1..<8 {
        let offset = index * cell - line / 2
        lines.fill(CGRect(x: offset, y: 0, width: line, height: canvas))
        lines.fill(CGRect(x: 0, y: offset, width: canvas, height: line))
    }
    guard let mask = lines.makeImage() else { fatalError("cannot render grid") }
    let ctx = context(canvas, canvas)
    let rect = CGRect(x: 0, y: 0, width: canvas, height: canvas)
    ctx.clip(to: rect, mask: mask)
    ctx.setFillColor(color.cgColor)
    ctx.fill(rect)
    guard let image = ctx.makeImage() else { fatalError("cannot render grid") }
    return image
}

func specialized(_ light: Any, _ dark: Any) -> [[String: Any]] {
    [["value": light], ["appearance": "dark", "value": dark]]
}

guard let template = try JSONSerialization.jsonObject(with: Data(contentsOf: source.appending(path: "icon.json"))) as? [String: Any],
      let catGroup = (template["groups"] as? [[String: Any]])?.first,
      let catLayer = (catGroup["layers"] as? [[String: Any]])?.first else {
    fatalError("unexpected icon.json in \(source.path)")
}
let cat = loadImage(source.appending(path: "Assets/musubi-cat.png"))

for variant in variants {
    let bundle = resources.appending(path: "\(variant.name).icon")
    let assets = bundle.appending(path: "Assets")
    try? FileManager.default.removeItem(at: bundle)
    try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)

    var layer = catLayer
    var groups: [[String: Any]] = []
    if variant.outlined {
        write(outlinedCat(cat, color: variant.light.fill), to: assets.appending(path: "musubi-cat-outline-light.png"))
        write(outlinedCat(cat, color: variant.dark.fill), to: assets.appending(path: "musubi-cat-outline-dark.png"))
        layer.removeValue(forKey: "image-name")
        layer["image-name-specializations"] = specialized("musubi-cat-outline-light.png", "musubi-cat-outline-dark.png")
        layer["position"] = ["scale": catScale * Double(cat.width) / Double(cat.width + catPadding * 2), "translation-in-points": [0, 0]]
    } else {
        try FileManager.default.copyItem(at: source.appending(path: "Assets/musubi-cat.png"), to: assets.appending(path: "musubi-cat.png"))
    }
    var group = catGroup
    group["layers"] = [layer]
    groups.append(group)

    if let light = variant.light.grid, let dark = variant.dark.grid {
        write(grid(light), to: assets.appending(path: "grid-light.png"))
        write(grid(dark), to: assets.appending(path: "grid-dark.png"))
        groups.append([
            "name": "Grid",
            "layers": [[
                "name": "Grid",
                "image-name-specializations": specialized("grid-light.png", "grid-dark.png"),
                "glass": false,
                "position": ["scale": 1, "translation-in-points": [0, 0]],
            ]],
            "shadow": ["kind": "none", "opacity": 0],
            "translucency": ["enabled": false, "value": 0],
            "specular": false,
        ])
    }

    var icon = template
    icon["fill-specializations"] = specialized(["solid": variant.light.fill.composer], ["solid": variant.dark.fill.composer])
    icon["groups"] = groups
    let data = try JSONSerialization.data(withJSONObject: icon, options: [.prettyPrinted, .sortedKeys])
    let json = try String(decoding: data, as: UTF8.self).replacing(Regex(#"-?\d+\.\d{6,}"#)) { match in
        String(format: "%.4f", Double(String(match.output[0].substring ?? "")) ?? 0)
    }
    try Data(json.utf8).write(to: bundle.appending(path: "icon.json"))
    print("wrote \(bundle.path)")
}
