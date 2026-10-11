import SwiftUI
import UIKit

@MainActor
enum MediaAnchors {
    private static let views = NSMapTable<NSString, AnchorView>.strongToWeakObjects()

    static func view(for id: String) -> UIView? {
        guard let view = views.object(forKey: id as NSString), view.id == id, view.window != nil else { return nil }
        return view
    }

    fileprivate static func register(_ view: AnchorView, id: String) {
        view.id = id
        views.setObject(view, forKey: id as NSString)
    }

    fileprivate final class AnchorView: UIView {
        var id = ""
    }
}

struct MediaAnchor: UIViewRepresentable {
    let id: String
    var radius: CGFloat = 0

    func makeUIView(context: Context) -> UIView {
        let view = MediaAnchors.AnchorView()
        view.isUserInteractionEnabled = false
        view.layer.cornerRadius = radius
        view.layer.cornerCurve = .continuous
        MediaAnchors.register(view, id: id)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        guard let view = view as? MediaAnchors.AnchorView else { return }
        MediaAnchors.register(view, id: id)
    }
}
