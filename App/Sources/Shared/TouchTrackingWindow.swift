import UIKit

final class TouchTrackingWindow: UIWindow {
    var lastTouch: CGPoint?

    override func sendEvent(_ event: UIEvent) {
        if let touch = event.allTouches?.first(where: { $0.phase == .began }) { lastTouch = touch.location(in: self) }
        super.sendEvent(event)
    }
}
