import LedgerPersistence
import SwiftUI
import UIKit

struct JoinNearbyView: View {
    @State var channel: NearbyChannel
    var onAccept: (String) -> Void

    var body: some View {
        VStack(spacing: Spacing.l) {
            Spacer()
            Image("state-nearby")
                .resizable()
                .scaledToFit()
                .frame(width: 160, height: 160)
                .accessibilityHidden(true)
            Text("Waiting for a nearby friend to invite you")
                .font(.system(.title2, design: .rounded, weight: .bold))
                .multilineTextAlignment(.center)
                .padding(.horizontal, Spacing.xl)
            Text(channel.supportsUWB
                 ? "Ask them to open Invite. Touch the two iPhones together, or tap your name in their list."
                 : "Ask them to open Invite and tap your name under Nearby iPhones.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Spacing.xl)
            if let message = channel.message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal, Spacing.xl)
                Button("Retry") { channel.retry() }
            } else { ProgressView() }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .background(Color.pageBackground)
        .onAppear { channel.start() }
        .onDisappear { channel.stop() }
        .alert(item: $channel.offer) { offer in
            Alert(
                title: Text("Join “\(offer.ledgerName)”?"),
                message: Text("\(offer.inviterName) invited you to join"),
                primaryButton: .default(Text("Join")) { onAccept(offer.token) },
                secondaryButton: .cancel(Text("Not Now"))
            )
        }
    }
}

final class JoinNearbyViewController: UIHostingController<JoinNearbyView> {
    let channel: NearbyChannel

    init() {
        weak var weakSelf: JoinNearbyViewController?
        let name = (try? AppServices.store.profile()?.displayName) ?? UIDevice.current.name
        let channel = NearbyChannel(role: .joiner(deviceId: AppServices.actorId), displayName: name)
        self.channel = channel
        super.init(rootView: JoinNearbyView(channel: channel) { token in
            guard let navigation = weakSelf?.navigationController else { return }
            JoinCoordinator.join(token: token, in: navigation)
        })
        weakSelf = self
        title = String(localized: "Join a Nearby Trip or Ledger")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
