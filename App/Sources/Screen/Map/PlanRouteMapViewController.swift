import UIKit

final class PlanRouteMapViewController: UIViewController {
    private let map: PlanRouteMapUIView

    init(model: PlanRouteModel) {
        map = PlanRouteMapUIView(model: model, interactive: true)
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Route")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func loadView() { view = map }
}
