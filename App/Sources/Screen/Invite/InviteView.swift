import LedgerDomain
import SwiftUI
import UIKit

struct InviteView: View {
    @State var model: InviteModel
    var onLeft: () -> Void
    @State private var confirmingLeave = false
    @State private var confirmingRevoke = false

    var body: some View {
        List {
            Section {
                if model.nearby.peers.isEmpty {
                    HStack(spacing: Spacing.m) {
                        ProgressView()
                        Text("正在寻找附近的 iPhone…").foregroundStyle(.secondary)
                    }
                }
                ForEach(model.nearby.peers) { peer in
                    HStack(spacing: Spacing.m) {
                        tileRow("iphone", peer.name, detail: peer.connected ? peer.distance.map { String(format: "约 %.1f 米", $0) } ?? "在附近" : "正在连接…")
                        Spacer()
                        if model.isMember(peer) {
                            Text("已加入").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        } else if peer.invited {
                            Label("已发送", systemImage: "checkmark.circle.fill").font(.footnote.weight(.semibold)).foregroundStyle(Color.matcha)
                        } else if peer.connected {
                            Button("邀请") { Task { await model.inviteNearby(peer.id) } }
                                .font(.footnote.weight(.semibold))
                                .disabled(model.inviteURL == nil)
                        } else {
                            ProgressView()
                        }
                    }
                }
            } header: {
                Text("附近的 iPhone")
            } footer: {
                Text(model.nearby.supportsUWB
                     ? "请对方打开 Musubicho，点首屏右上角「+」里的「加入附近的旅行或账本」。两台 iPhone 碰一下会自动发送邀请。"
                     : "请对方打开 Musubicho，点首屏右上角「+」里的「加入附近的旅行或账本」，然后在这里点对方的名字。")
            }
            .listRowBackground(Color.cardBackground)

            Section {
                if let url = model.inviteURL {
                    ShareLink(item: url, subject: Text("加入「\(model.ledger.name)」"), message: Text("一起在 Musubicho 记「\(model.ledger.name)」的账")) {
                        tileRow("link", "发送邀请链接", detail: "7 天内有效，发到群里谁都能加入")
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("invite-link")
                    .accessibilityValue(url.absoluteString)
                } else if model.loading {
                    HStack { ProgressView(); Text("正在准备邀请…").foregroundStyle(.secondary) }
                }
                Button("作废所有邀请链接") { confirmingRevoke = true }
                    .disabled(model.inviteURL == nil)
                    .confirmationDialog("作废后，之前发出的邀请链接都不能再用来加入。已经加入的成员不受影响。", isPresented: $confirmingRevoke, titleVisibility: .visible) {
                        Button("作废链接", role: .destructive) { Task { await model.revokeLinks() } }
                    }
            } header: {
                Text("远程邀请")
            }
            .listRowBackground(Color.cardBackground)

            if !model.members.isEmpty {
                Section("已加入的 iPhone") {
                    ForEach(model.members) { member in
                        HStack(spacing: Spacing.m) {
                            AvatarView(name: member.name, avatar: member.avatar, size: 32)
                            Text(member.isMe ? "\(member.name)（你）" : member.name)
                        }
                        .swipeActions {
                            if !member.isMe {
                                Button("移除", role: .destructive) { Task { await model.remove(member) } }
                            }
                        }
                    }
                }
                .listRowBackground(Color.cardBackground)
            }

            Section {
                Button(model.ledger.isTrip ? "退出这趟旅行" : "退出这本账", role: .destructive) { confirmingLeave = true }
                    .confirmationDialog("退出后在你的手机上变为只读，其他成员不受影响。", isPresented: $confirmingLeave, titleVisibility: .visible) {
                        Button(model.ledger.isTrip ? "退出这趟旅行" : "退出这本账", role: .destructive) {
                            Task { if await model.leave() { onLeft() } }
                        }
                    }
            }
            .listRowBackground(Color.cardBackground)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
        .listSectionSpacing(Spacing.l)
        .task {
            await model.prepare()
            // ponytail: polls the relay every 5 s while this page is open; switch to an SSE membership event if the relay grows one.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                await model.refreshMembers()
            }
        }
        .onAppear { model.nearby.start() }
        .onDisappear { model.nearby.stop() }
        .refreshable { await model.prepare() }
    }

    private func tileRow(_ symbol: String, _ title: String, detail: String) -> some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 32, height: 32)
                .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

final class InviteViewController: UIHostingController<InviteView> {
    init(ledger: Ledger) {
        weak var weakSelf: InviteViewController?
        super.init(rootView: InviteView(model: InviteModel(ledger: ledger)) { weakSelf?.navigationController?.popViewController(animated: true) })
        weakSelf = self
        title = "邀请"
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
