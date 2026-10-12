import SwiftUI
import UIKit

final class ClipMessageViewController: UIViewController {
    enum State {
        case joining
        case noInvite
        case failed(String, retry: () -> Void)
    }

    var state: State {
        didSet { host.rootView = ClipMessageView(state: state) }
    }

    private let host: UIHostingController<ClipMessageView>

    init(state: State) {
        self.state = state
        host = UIHostingController(rootView: ClipMessageView(state: state))
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}

struct ClipMessageView: View {
    var state: ClipMessageViewController.State

    var body: some View {
        VStack(spacing: Spacing.l) {
            switch state {
            case .joining:
                ProgressView()
                Text("Joining the trip…").font(.body).foregroundStyle(.secondary)
            case .noInvite:
                Text("Open an invite link").font(.system(.title2, design: .rounded, weight: .bold))
                Text("Ask a travel companion to share the trip's invite link with you, then tap it.")
                    .font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
            case let .failed(message, retry):
                Text("Couldn't join").font(.system(.title2, design: .rounded, weight: .bold))
                Text(message).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Try Again", action: retry).buttonStyle(.capsule(.primary))
            }
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.pageBackground)
    }
}
