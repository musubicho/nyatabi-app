import CoreGraphics

struct StoryMetrics {
    var unit: CGFloat
    var horizon: CGFloat

    init(size: CGSize, spread: Bool) {
        if spread {
            // The scene page has no caption under the road, so the road sits near the bottom edge instead.
            unit = size.width / 390
            horizon = size.height - 64 * unit - 24
        } else {
            // 694 = iPhone SE's 667pt height at its 375/390 scale, so every phone keeps the width-based unit.
            unit = min(size.width / 390, size.height / 694)
            horizon = size.height * 0.56
        }
    }
}

struct StorySpread: Equatable {
    var sceneWidth: CGFloat
    var pageX: CGFloat

    init?(size: CGSize, fold: CGRect?) {
        guard size.width > size.height else { return nil }
        if let fold, fold.height > fold.width, fold.minX > 0, fold.maxX < size.width {
            sceneWidth = fold.minX
            pageX = fold.maxX
        } else {
            sceneWidth = size.width / 2 - 20
            pageX = size.width / 2 + 20
        }
    }
}
