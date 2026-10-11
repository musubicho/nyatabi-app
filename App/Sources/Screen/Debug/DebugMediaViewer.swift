import LedgerPersistence
import UIKit

@MainActor
enum DebugMediaViewer {
    static let states: [(id: String, title: String)] = [
        ("chat", "Chat Photos"),
        ("downloading", "Still Downloading"),
        ("failed", "Failed, Then Retry"),
        ("receipt", "Receipt"),
        ("pdf", "PDF"),
        ("single", "Single Photo"),
    ]

    static func open(_ state: String, from controller: UIViewController) {
        let viewer: MediaViewerController
        switch state {
        case "downloading": viewer = MediaViewerController(items: chat(delay: .milliseconds(450)), index: 1)
        case "failed": viewer = MediaViewerController(items: [failing()], index: 0)
        case "receipt": viewer = receipt()
        case "pdf": viewer = MediaViewerController(items: [pdf()].compactMap { $0 }, index: 0)
        case "single": viewer = MediaViewerController(items: Array(chat(delay: nil).prefix(1)), index: 0)
        default: viewer = MediaViewerController(items: chat(delay: nil), index: 2)
        }
        viewer.present(from: controller)
    }

    private static let photos = ["login-fuji", "login-cat", "login-shanghai-near", "login-promenade-near", "login-london-far"]
    private static let people: [(name: String, avatar: String?)] = [("neko", "neko"), ("百合", "shiba"), ("Taro", nil)]
    private static let captions = ["晚饭前在中之岛拍的，楼上能看到整条河", "", "到了", "", "明天集合改到京都站中央口"]

    private static func chat(delay: Duration?) -> [MediaItem] {
        photos.enumerated().compactMap { offset, name in
            guard let jpeg = photo(name), let variants = ImageVariants.make(original: jpeg), let full = UIImage(data: jpeg) else { return nil }
            let person = people[offset % people.count]
            let header = MediaHeader(leading: .person(name: person.name, avatar: person.avatar), title: person.name,
                                     subtitle: "Today 14:\(10 + offset) · 大阪 · 在路上")
            let source = MediaImageSource(thumbnail: delay == nil ? UIImage(data: variants.thumbnail) : nil, thumbhash: variants.thumbhash,
                                          size: CGSize(width: variants.width, height: variants.height)) { progress in
                if let delay {
                    for step in 1...8 {
                        try? await Task.sleep(for: delay)
                        progress(Double(step) / 8)
                    }
                }
                return full
            }
            return MediaItem(id: name, header: header, caption: captions[offset], content: .image(source))
        }
    }

    private static func failing() -> MediaItem {
        var attempts = 0
        let jpeg = photo("login-cat")
        let variants = jpeg.flatMap(ImageVariants.make)
        let source = MediaImageSource(thumbhash: variants?.thumbhash, size: variants.map { CGSize(width: $0.width, height: $0.height) }) { progress in
            attempts += 1
            progress(0.3)
            try? await Task.sleep(for: .milliseconds(600))
            return attempts > 1 ? jpeg.flatMap(UIImage.init(data:)) : nil
        }
        return MediaItem(id: "failing", header: MediaHeader(leading: .person(name: "百合", avatar: "shiba"), title: "百合", subtitle: "Today 14:22"),
                         content: .image(source))
    }

    private static func receipt() -> MediaViewerController {
        let image = UIImage(named: "login-cat") ?? UIImage()
        let viewer = MediaViewerController(items: [MediaItem(id: "receipt", label: String(localized: "Receipt"),
                                                             header: MediaHeader(leading: .symbol("fork.knife", color: .systemOrange), title: "小馆 28139 号店",
                                                                                 subtitle: "Sep 29 · CN¥175.00 · paid by innei"),
                                                             content: .image(.ready(image)))], index: 0)
        viewer.primaryAction = (String(localized: "Open Expense"), { _ in Toast.show("Open Expense") })
        return viewer
    }

    private static func pdf() -> MediaItem? {
        let url = FileManager.default.temporaryDirectory.appending(path: "media-viewer-sample.pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        do {
            try renderer.writePDF(to: url) { context in
                for page in 1...5 {
                    context.beginPage()
                    let title = NSAttributedString(string: "Card statement · page \(page)", attributes: [.font: UIFont.boldSystemFont(ofSize: 24)])
                    title.draw(at: CGPoint(x: 48, y: 56))
                    for row in 0..<18 {
                        let line = NSAttributedString(string: "10/\(row + 1)   Kyoto Station Bento   ¥\(1200 + row * 37)", attributes: [.font: UIFont.systemFont(ofSize: 14)])
                        line.draw(at: CGPoint(x: 48, y: 120 + row * 30))
                    }
                }
            }
        } catch { return nil }
        return MediaItem(id: "pdf", header: MediaHeader(leading: .symbol("doc.text", color: .systemOrange), title: "Card statement September.pdf",
                                                        subtitle: "5 pages · shared Oct 10"), content: .pdf(url))
    }

    private static func photo(_ asset: String) -> Data? {
        guard let image = UIImage(named: asset) else { return nil }
        let format = UIGraphicsImageRendererFormat(for: UITraitCollection(userInterfaceStyle: .light))
        format.opaque = true
        format.scale = 1
        return UIGraphicsImageRenderer(size: image.size, format: format).image { context in
            UIColor(red: 0.84, green: 0.91, blue: 0.95, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: image.size))
            image.draw(at: .zero)
        }.jpegData(compressionQuality: 0.8)
    }
}
