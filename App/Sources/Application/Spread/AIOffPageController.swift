import LedgerDomain
import SwiftUI
import UIKit

final class AIOffPageController: UIHostingController<AIOffPage>, SpreadPlaced {
    var spreadPlacement: SpreadRole { .filler }

    init(ledger: Ledger) {
        super.init(rootView: AIOffPage())
        rootView = AIOffPage { [weak self] in
            AIPreference.shared.isEnabled = true
            guard let chat = try? ChatViewController(ledger: ledger) else { return }
            self?.navigationController?.setViewControllers([chat], animated: true)
        }
        view.backgroundColor = .pageBackground
    }

    @available(*, unavailable)
    @MainActor required dynamic init?(coder aDecoder: NSCoder) { nil }
}

struct AIOffPage: View {
    var onTurnOn: () -> Void = {}

    var body: some View {
        ContentUnavailableView {
            Label("AI Is Off", musubi: "sparkles", size: 56)
        } description: {
            Text("Turn on AI to record and ask about this ledger in a chat beside it.")
        } actions: {
            Button("Turn On AI", action: onTurnOn)
                .buttonStyle(.capsule(.primary))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.pageBackground)
    }
}
