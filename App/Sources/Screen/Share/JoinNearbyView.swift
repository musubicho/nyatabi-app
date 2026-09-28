import LedgerPersistence
import SwiftUI
import UIKit

struct JoinNearbyView: View {
    @State var channel: NearbyChannel
    var onAccept: (String) -> Void

    var body: some View {
        VStack(spacing: Spacing.l) {
            Spacer()
            Image(systemName: "person.2.wave.2")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 72, height: 72)
                .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
            Text("等待附近的朋友邀请你")
                .font(.system(.title2, design: .rounded, weight: .bold))
            Text(channel.supportsUWB
                 ? "让对方打开「共享账本」。两台 iPhone 碰一下，或者在对方的列表里点你的名字。"
                 : "让对方打开「共享账本」，在「附近的 iPhone」里点你的名字。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Spacing.xl)
            ProgressView()
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .background(Color.pageBackground)
        .onAppear { channel.start() }
        .onDisappear { channel.stop() }
        .alert(item: $channel.offer) { offer in
            Alert(
                title: Text("加入「\(offer.ledgerName)」？"),
                message: Text("\(offer.inviterName) 邀请你一起记账"),
                primaryButton: .default(Text("加入")) { onAccept(offer.token) },
                secondaryButton: .cancel(Text("不了"))
            )
        }
    }
}

final class JoinNearbyViewController: UIHostingController<JoinNearbyView> {
    init() {
        weak var weakSelf: JoinNearbyViewController?
        let name = (try? AppServices.store.profile()?.displayName) ?? UIDevice.current.name
        super.init(rootView: JoinNearbyView(channel: NearbyChannel(role: .joiner(deviceId: AppServices.actorId), displayName: name)) { token in
            guard let navigation = weakSelf?.navigationController else { return }
            JoinCoordinator.join(token: token, in: navigation)
        })
        weakSelf = self
        title = "加入附近的账本"
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
