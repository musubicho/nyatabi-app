import LedgerPersistence
import UIKit

final class DebugComposerGalleryController: UIViewController {
    private struct Sample {
        var id: String
        var title: String
        var notice: String
        var action: String?
        var symbol = "sparkles"
        var floats = true
        var enabled = true
        var chip = false
    }

    private static let samples: [Sample] = [
        Sample(id: "composer-chat-editing", title: "并进玻璃 · AI 聊天 · 编辑消息", notice: "Editing · Sending replaces the reply below", action: "Cancel", floats: false),
        Sample(id: "composer-group-editing", title: "并进玻璃 · 群聊 · 编辑消息", notice: "Editing message", action: "Cancel", symbol: "pencil", floats: false),
        Sample(id: "composer-group-reply", title: "并进玻璃 · 群聊 · 回复", notice: "Replying to Nana", action: "Cancel", symbol: "arrowshape.turn.up.left", floats: false),
        Sample(id: "composer-sign-in", title: "独立胶囊 · 登录提示", notice: AISource.signInNotice, action: "Sign In"),
        Sample(id: "composer-chat-readonly", title: "独立胶囊 · AI 聊天 · 已不是成员，只读", notice: SyncWriteError.ledgerReadOnly.localizedDescription, enabled: false),
        Sample(id: "composer-chat-completed", title: "独立胶囊 · AI 聊天 · 旅行已完成", notice: "Completed · Read-only analysis"),
        Sample(id: "composer-chat-unavailable", title: "独立胶囊 · AI 聊天 · AI 暂时不可用", notice: "AI is temporarily unavailable", enabled: false),
        Sample(id: "composer-chat-quota", title: "独立胶囊 · AI 聊天 · 额度用完", notice: "This month's free AI quota is used up. It resets on Nov 1 · Buy more or upgrade"),
        Sample(id: "composer-chat-photo-quota", title: "独立胶囊 · AI 聊天 · 图片识别额度用完，带附件行",
               notice: "Today's free photo recognitions are used up; resets Oct 14, 00:00 · Buy more", chip: true),
        Sample(id: "composer-chat-local-setup", title: "独立胶囊 · AI 聊天 · 本地 AI 未配置", notice: "Local AI isn't set up. Tap to set it up.", action: "Settings", enabled: false),
        Sample(id: "composer-chat-lobehub", title: "独立胶囊 · AI 聊天 · LobeHub 未登录", notice: "Sign in to LobeHub to use the AI assistant", action: "Settings", enabled: false),
        Sample(id: "composer-group-ended", title: "独立胶囊 · 群聊 · 旅行已结束", notice: "This trip has ended", symbol: "checkmark.seal", enabled: false),
        Sample(id: "composer-group-left", title: "独立胶囊 · 群聊 · 已不在这趟旅行", notice: "You're no longer on this trip", symbol: "person.crop.circle.badge.xmark", enabled: false),
    ]

    private let scroll = UIScrollView()
    private let column = UIStackView()
    private var composers: [(ChatComposerView, Sample)] = []
    private var showsNotices = true

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "输入框提示条"
        view.backgroundColor = .pageBackground
        view.accessibilityIdentifier = "gallery-composer-screen"
        navigationItem.largeTitleDisplayMode = .never
        let toggle = UIBarButtonItem(title: "Toggle", primaryAction: UIAction { [weak self] _ in self?.toggleNotices() })
        toggle.accessibilityIdentifier = "composer-gallery-toggle"
        navigationItem.rightBarButtonItem = toggle
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        scroll.keyboardDismissMode = .interactive
        view.keyboardLayoutGuide.usesBottomSafeArea = false
        column.axis = .vertical
        column.spacing = Spacing.xl
        column.isLayoutMarginsRelativeArrangement = true
        column.layoutMargins = UIEdgeInsets(top: Spacing.l, left: 0, bottom: Spacing.xl, right: 0)
        column.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(column)
        for sample in Self.samples { column.addArrangedSubview(block(sample)) }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            column.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            column.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            column.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            column.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
        ])
    }

    private func block(_ sample: Sample) -> UIView {
        let caption = UILabel()
        caption.text = sample.title
        caption.font = .preferredFont(forTextStyle: .footnote)
        caption.textColor = .secondaryLabel
        caption.numberOfLines = 0
        let captionRow = UIStackView(arrangedSubviews: [caption])
        captionRow.isLayoutMarginsRelativeArrangement = true
        captionRow.layoutMargins = UIEdgeInsets(top: 0, left: Spacing.l, bottom: 0, right: Spacing.l)
        let composer = ChatComposerView()
        composer.accessibilityIdentifier = sample.id
        composer.showsEdgeFade = false
        composer.placeholder = "Message"
        composer.attachmentActions = composer.photoActions
        composer.isEnabled = sample.enabled
        composer.noticeSymbol = sample.symbol
        composer.noticeFloats = sample.floats
        composer.noticeAction = sample.action
        composer.notice = sample.notice
        composer.onNoticeTap = { Toast.show(sample.action ?? sample.notice) }
        composer.onSend = { [weak composer] _ in composer?.clear() }
        if sample.chip {
            let chip = UIButton.capsule(.neutral, small: true)
            chip.configuration?.title = "Chip"
            composer.leadingChip = chip
        }
        composers.append((composer, sample))
        let block = UIStackView(arrangedSubviews: [captionRow, composer])
        block.axis = .vertical
        block.spacing = Spacing.xs
        return block
    }

    private func toggleNotices() {
        showsNotices.toggle()
        for (composer, sample) in composers { composer.notice = showsNotices ? sample.notice : nil }
    }
}
