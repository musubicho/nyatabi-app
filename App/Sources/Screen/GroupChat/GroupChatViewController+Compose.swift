import CryptoKit
import LedgerDomain
import LedgerPersistence
import LedgerSync
import UIKit

extension GroupChatViewController {
    func configureComposer() {
        composer.placeholder = String(localized: "Message")
        composer.sendLabel = String(localized: "Send")
        composer.attachmentLimit = 10
        composer.attachmentActions = { [weak self] in
            guard let self else { return [] }
            return composer.photoActions() + [
                UIAction(title: String(localized: "Location"), musubi: "location") { [weak self] _ in self?.openLocationSheet() },
            ]
        }
        composer.attachmentLabel = String(localized: "Add Attachment")
        composer.showsLocation = false
        composer.onTextChange = { [weak self] text in self?.updateMentions(text) }
        composer.onHeightChange = { [weak self] in self?.view.setNeedsLayout() }
        composer.onNoticeTap = { [weak self] in
            guard let self else { return }
            if replyTo == nil, editingId == nil, let agentNotice { return openAgentNotice(agentNotice) }
            replyTo = nil
            if editingId != nil {
                editingId = nil
                composer.clear()
            }
        }
        composer.onSend = { [weak self] text in self?.send(text) }
        composer.attachScrollEdge(to: collectionView)
        composer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(composer)
        mentionStrip.axis = .horizontal
        mentionStrip.spacing = Spacing.s
        mentionStrip.isHidden = true
        mentionStrip.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(mentionStrip)
        NSLayoutConstraint.activate([
            composer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            composer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            composer.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            mentionStrip.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Spacing.l),
            mentionStrip.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -Spacing.l),
            mentionStrip.bottomAnchor.constraint(equalTo: composer.topAnchor, constant: -Spacing.s),
        ])
        updateComposerMode()
    }

    func updateComposerMode() {
        guard isViewLoaded else { return }
        let member = people.me != nil
        composer.isEnabled = !isReadOnly && member
        composer.showsAttachments = editingId == nil && !isReadOnly
        let draftNotice = !isEnded && !isReadOnly && member && (editingId != nil || replyTo.flatMap { rows[$0] } != nil)
        composer.noticeFloats = !draftNotice
        if isEnded {
            composer.noticeSymbol = "checkmark.seal"
            composer.notice = String(localized: "This trip has ended")
            composer.noticeAction = nil
        } else if isReadOnly || !member {
            composer.noticeSymbol = "person.crop.circle.badge.xmark"
            composer.notice = String(localized: "You're no longer on this trip")
            composer.noticeAction = nil
        } else if editingId != nil {
            composer.noticeSymbol = "pencil"
            composer.notice = String(localized: "Editing message")
            composer.noticeAction = String(localized: "Cancel")
        } else if let replyTo, let row = rows[replyTo] {
            composer.noticeSymbol = "arrowshape.turn.up.left"
            composer.notice = String(localized: "Replying to \(row.sender)")
            composer.noticeAction = String(localized: "Cancel")
        } else if let agentNotice {
            composer.noticeSymbol = "sparkles"
            composer.notice = agentNotice.text
            composer.noticeAction = agentNotice.action
        } else {
            composer.notice = nil
            composer.noticeAction = nil
        }
    }

    func replyAction(at indexPath: IndexPath) -> (() -> Void)? {
        guard !isReadOnly, let id = dataSource.itemIdentifier(for: indexPath)?.messageId, let row = rows[id], !row.recalled, row.status == .sent else { return nil }
        return { [weak self] in self?.startReply(to: id) }
    }

    func startReply(to id: EntityID) {
        editingId = nil
        replyTo = id
        composer.focusInput(true)
    }

    func startEditing(_ message: GroupMessage) {
        replyTo = nil
        editingId = message.id
        chosenMentions = Dictionary(message.mentions.compactMap { id in people.name(ofParticipant: id).map { ($0, id) } }, uniquingKeysWith: { $1 })
        composer.clear()
        composer.text = message.body
        composer.focusInput(true)
    }

    private func send(_ text: String) {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard body.utf16.count <= GroupSync.bodyLimit else {
            return Toast.show(String(localized: "Message is too long"), detail: String(localized: "Keep it under \(GroupSync.bodyLimit) characters."), style: .failure)
        }
        let mentions = chosenMentions.filter { body.contains("@" + $0.key) }.map(\.value).sorted()
        let ledgerId = ledger.id
        if mentions.contains(GroupMessage.agentParticipantId) { agentNotice = nil }
        if let editingId {
            guard !body.isEmpty else { return }
            self.editingId = nil
            composer.clear()
            chosenMentions = [:]
            updateMentions("")
            Task {
                do {
                    try await AppServices.group.edit(ledgerId: ledgerId, id: editingId, body: body, mentions: mentions)
                } catch {
                    Toast.show(String(localized: "Couldn't edit"), detail: NetworkFailure.message(error), style: .failure)
                }
            }
            return
        }
        guard let participantId = people.me else { return }
        let jpegs = composer.agentImages.map(\.data)
        guard !body.isEmpty || !jpegs.isEmpty else { return }
        let senderName = people.participants[participantId]?.name ?? ""
        let origin = jpegs.isEmpty ? composer.sendOrigin() : nil
        let replyTo = replyTo
        self.replyTo = nil
        chosenMentions = [:]
        composer.clear()
        updateMentions("")
        do {
            let images = try jpegs.map { try Self.draftImage($0, ledgerId: ledgerId) }
            Task {
                do {
                    try await AppServices.group.send(ledgerId: ledgerId, body: body, mentions: mentions, replyTo: replyTo, images: images,
                                                     participantId: participantId, senderName: senderName)
                } catch {
                    Toast.show(String(localized: "Couldn't send"), detail: NetworkFailure.message(error), style: .failure)
                }
            }
            if let origin { beginSend(body, from: origin) } else { scrollToBottom(animated: true) }
        } catch {
            Toast.show(String(localized: "Couldn't send"), detail: NetworkFailure.message(error), style: .failure)
        }
    }

    private func openLocationSheet() {
        guard !isReadOnly, let participantId = people.me, presentedViewController == nil else { return }
        let senderName = people.participants[participantId]?.name ?? ""
        let ledgerId = ledger.id
        composer.focusInput(false)
        let sheet = GroupLocationSheet(ledgerId: ledgerId, onSend: { [weak self] point in
            self?.dismiss(animated: true)
            self?.sendLocation(point, participantId: participantId, senderName: senderName)
        }, onShare: { [weak self] expiresAt in
            try await AppServices.group.sendLiveLocation(ledgerId: ledgerId, expiresAt: expiresAt, participantId: participantId, senderName: senderName)
            self?.dismiss(animated: true)
            self?.scrollToBottom(animated: true)
        })
        let navigation = UINavigationController(rootViewController: sheet)
        navigation.sheetPresentationController?.detents = [sheet.fittingDetent, .large()]
        navigation.sheetPresentationController?.prefersGrabberVisible = true
        present(navigation, animated: true)
    }

    private func sendLocation(_ point: GroupPoint, participantId: String, senderName: String) {
        let ledgerId = ledger.id
        Task {
            do {
                try await AppServices.group.sendLocation(ledgerId: ledgerId, point: point, participantId: participantId, senderName: senderName)
            } catch {
                Toast.show(String(localized: "Couldn't send"), detail: NetworkFailure.message(error), style: .failure)
            }
        }
        scrollToBottom(animated: true)
    }

    private static func draftImage(_ jpeg: Data, ledgerId: EntityID) throws -> GroupDraftImage {
        guard let variants = ImageVariants.make(original: jpeg) else { throw CocoaError(.fileReadCorruptFile) }
        let sha256 = hex(SHA256.hash(data: jpeg))
        let thumb = hex(SHA256.hash(data: variants.thumbnail))
        let file = "\(sha256).jpg"
        let thumbFile = "\(thumb).jpg"
        try FileManager.default.createDirectory(at: AppServices.groupDrafts, withIntermediateDirectories: true)
        try jpeg.write(to: AppServices.groupDrafts.appending(path: file))
        try variants.thumbnail.write(to: AppServices.groupDrafts.appending(path: thumbFile))
        Task { @MainActor in
            GroupImageCache.shared.store(jpeg, ledgerId: ledgerId, sha256: sha256)
            GroupImageCache.shared.store(variants.thumbnail, ledgerId: ledgerId, sha256: thumb)
        }
        return GroupDraftImage(sha256: sha256, thumb: thumb, thumbhash: variants.thumbhash, width: variants.width, height: variants.height,
                               file: file, thumbFile: thumbFile)
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    private func updateMentions(_ text: String) {
        mentionStrip.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard let query = Self.mentionQuery(in: text) else {
            mentionStrip.isHidden = true
            return view.setNeedsLayout()
        }
        let candidates = people.mentionCandidates(matching: query, includeAgent: AISource.groupAgentReady)
        for mention in candidates {
            let button = UIButton.capsule(.neutral)
            button.configuration?.title = mention.name
            if mention.isAgent {
                button.configuration?.image = GroupAgentAvatarView.image(size: 20)
                button.configuration?.imagePadding = Spacing.xs + 2
                button.configuration?.contentInsets.leading = Spacing.xs
                button.accessibilityIdentifier = "group-mention-agent"
            }
            button.addAction(UIAction { [weak self] _ in self?.choose(mention) }, for: .primaryActionTriggered)
            mentionStrip.addArrangedSubview(button)
        }
        mentionStrip.isHidden = candidates.isEmpty
        view.setNeedsLayout()
    }

    private func choose(_ mention: GroupPeople.Mention) {
        var text = composer.text
        guard let at = text.lastIndex(of: "@") else { return }
        text.replaceSubrange(at..., with: "@\(mention.name) ")
        chosenMentions[mention.name] = mention.id
        composer.text = text
        updateMentions(text)
    }

    static func mentionQuery(in text: String) -> String? {
        guard let at = text.lastIndex(of: "@") else { return nil }
        if at > text.startIndex, !text[text.index(before: at)].isWhitespace { return nil }
        let query = text[text.index(after: at)...]
        return query.contains(where: \.isWhitespace) ? nil : String(query)
    }
}
