import LedgerDomain
import UIKit

extension HomeHeroView {
    func buildCard() {
        backgroundColor = .clear
        card.backgroundColor = .cardBackground
        card.layer.cornerRadius = 22
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        column.axis = .vertical
        column.spacing = Spacing.l
        column.isLayoutMarginsRelativeArrangement = true
        column.layoutMargins = UIEdgeInsets(top: 18 + Spacing.xs, left: 18, bottom: 18, right: 18)
        column.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(column)
    }

    func buildHeader() {
        caption.accessibilityIdentifier = "hero-caption"
        name.numberOfLines = 2
        meta.numberOfLines = 2
        daysLeft.textAlignment = .right
        daysLeft.setContentHuggingPriority(.defaultLow, for: .horizontal)
        daysLeft.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        caption.setContentHuggingPriority(.required, for: .horizontal)
        caption.setContentCompressionResistancePriority(.required, for: .horizontal)
        [caption, daysLeft].forEach(captionRow.addArrangedSubview)
        captionRow.alignment = .lastBaseline
        captionRow.spacing = Spacing.s
        let titles = UIStackView(arrangedSubviews: [captionRow, dayLine, name, meta])
        titles.axis = .vertical
        titles.alignment = .leading
        titles.spacing = Spacing.xs
        // Hiragino Mincho draws descenders below the label's frame, so the line needs more room than the 4pt it looks like.
        titles.setCustomSpacing(6, after: captionRow)
        captionRow.widthAnchor.constraint(equalTo: titles.widthAnchor).isActive = true
        dayLine.widthAnchor.constraint(equalTo: titles.widthAnchor).isActive = true
        titles.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let gap = UIView()
        gap.widthAnchor.constraint(equalToConstant: Self.coverSide).isActive = true
        let header = UIStackView(arrangedSubviews: [titles, gap])
        header.alignment = .top
        header.spacing = Spacing.m
        column.addArrangedSubview(header)
    }

    func buildLedger() {
        monthTitle.textColor = .secondaryLabel
        monthAmount.adjustsFontSizeToFitWidth = true
        monthAmount.minimumScaleFactor = 0.6
        let month = UIStackView(arrangedSubviews: [monthTitle, monthAmount])
        month.axis = .vertical
        month.alignment = .leading
        month.spacing = 2
        month.isAccessibilityElement = true
        month.accessibilityIdentifier = "hero-month"
        oweTitle.textColor = .secondaryLabel
        oweBlock.axis = .vertical
        oweBlock.alignment = .leading
        oweBlock.spacing = 2
        oweBlock.addArrangedSubview(oweTitle)
        oweBlock.addArrangedSubview(oweAmount)
        oweBlock.setContentHuggingPriority(.required, for: .horizontal)
        let monthRow = UIStackView(arrangedSubviews: [month, oweBlock])
        monthRow.alignment = .bottom
        monthRow.spacing = Spacing.l
        ledger.axis = .vertical
        ledger.spacing = Spacing.s
        ledger.addArrangedSubview(monthRow)
        legend.textColor = .secondaryLabel
        legend.numberOfLines = 1
        legend.adjustsFontSizeToFitWidth = true
        legend.minimumScaleFactor = 0.8
        shareBlock.axis = .vertical
        shareBlock.spacing = Spacing.s
        shareBlock.addArrangedSubview(shares)
        shareBlock.addArrangedSubview(legend)
        shares.isAccessibilityElement = false
        ledger.addArrangedSubview(shareBlock)
        hint.textColor = .secondaryLabel
        hint.numberOfLines = 0
        ledger.addArrangedSubview(hint)
        todayTitle.textColor = .secondaryLabel
        todayRows.axis = .vertical
        todayRows.spacing = Spacing.s
        let todayColumn = UIStackView(arrangedSubviews: [todayTitle, todayRows])
        todayColumn.axis = .vertical
        todayColumn.spacing = Spacing.s
        todayColumn.translatesAutoresizingMaskIntoConstraints = false
        let hairline = UIView()
        hairline.backgroundColor = UIColor.label.withAlphaComponent(0.08)
        hairline.translatesAutoresizingMaskIntoConstraints = false
        todayBlock.addSubview(hairline)
        todayBlock.addSubview(todayColumn)
        NSLayoutConstraint.activate([
            hairline.topAnchor.constraint(equalTo: todayBlock.topAnchor),
            hairline.leadingAnchor.constraint(equalTo: todayBlock.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: todayBlock.trailingAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1),
            todayColumn.topAnchor.constraint(equalTo: todayBlock.topAnchor, constant: Spacing.m),
            todayColumn.leadingAnchor.constraint(equalTo: todayBlock.leadingAnchor),
            todayColumn.trailingAnchor.constraint(equalTo: todayBlock.trailingAnchor),
            todayColumn.bottomAnchor.constraint(equalTo: todayBlock.bottomAnchor),
        ])
        ledger.addArrangedSubview(todayBlock)
        column.addArrangedSubview(ledger)
        column.addArrangedSubview(progress)
        column.addArrangedSubview(upNext)
        column.addArrangedSubview(stats)
    }

    func buildBalance() {
        balanceCaption.textColor = .secondaryLabel
        balanceValue.adjustsFontSizeToFitWidth = true
        balanceValue.minimumScaleFactor = 0.6
        balanceBlock.axis = .vertical
        balanceBlock.alignment = .leading
        balanceBlock.spacing = 2
        balanceBlock.addArrangedSubview(balanceCaption)
        balanceBlock.addArrangedSubview(balanceValue)
        balanceBlock.isAccessibilityElement = true
        balanceBlock.accessibilityIdentifier = "hero-trip-total"
        balanceValue.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        mineCaption.textColor = .secondaryLabel
        mineValue.adjustsFontSizeToFitWidth = true
        mineValue.minimumScaleFactor = 0.7
        mineBlock.axis = .vertical
        mineBlock.alignment = .leading
        mineBlock.spacing = 2
        mineBlock.addArrangedSubview(mineCaption)
        mineBlock.addArrangedSubview(mineValue)
        mineBlock.isAccessibilityElement = true
        mineBlock.accessibilityIdentifier = "hero-my-share"
        mineBlock.setContentHuggingPriority(.required, for: .horizontal)
        mineBlock.setContentCompressionResistancePriority(.required, for: .horizontal)
        backStatus.numberOfLines = 0
        backStatus.isAccessibilityElement = true
        backStatus.accessibilityIdentifier = "hero-balance"
        let figures = UIStackView(arrangedSubviews: [balanceBlock, mineBlock])
        figures.alignment = .bottom
        figures.spacing = Spacing.l
        backRow.axis = .vertical
        backRow.alignment = .leading
        backRow.spacing = Spacing.s
        backRow.addArrangedSubview(figures)
        backRow.addArrangedSubview(backStatus)
        column.addArrangedSubview(backRow)
        openItems.textColor = .secondaryLabel
        openItems.numberOfLines = 0
        column.addArrangedSubview(openItems)
    }

    func buildActions() {
        faces.spacing = -8
        faces.alignment = .center
        [midSpacer, endSpacer].forEach {
            $0.setContentHuggingPriority(.init(1), for: .horizontal)
            $0.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            $0.widthAnchor.constraint(greaterThanOrEqualToConstant: Spacing.s).isActive = true
        }
        tools.alignment = .fill
        tools.spacing = Spacing.s
        tools.distribution = .fillProportionally
        [write, scan].forEach(tools.addArrangedSubview)
        tools.setContentHuggingPriority(.required, for: .horizontal)
        tools.setContentCompressionResistancePriority(UILayoutPriority(749), for: .horizontal)
        actions.alignment = .fill
        actions.spacing = Spacing.s
        // Ledger and live expand midSpacer so the pair trails. Upcoming and back expand endSpacer so the primary trails.
        [faces, midSpacer, tools, endSpacer, primary].forEach(actions.addArrangedSubview)
        faces.setContentHuggingPriority(.required, for: .horizontal)
        faces.setContentCompressionResistancePriority(.required, for: .horizontal)
        primary.setContentHuggingPriority(.required, for: .horizontal)
        primary.setContentCompressionResistancePriority(.required, for: .horizontal)
        column.addArrangedSubview(actions)

        write.accessibilityIdentifier = "hero-write"
        scan.accessibilityIdentifier = "hero-scan"
        write.addAction(UIAction { [weak self] _ in self?.onWrite() }, for: .primaryActionTriggered)
        scan.addAction(UIAction { [weak self] _ in self?.onScan(.camera) }, for: .primaryActionTriggered)
        scan.menu = UIMenu(children: [
            UIAction(title: String(localized: "Take Photo"), musubi: "camera") { [weak self] _ in self?.onScan(.camera) },
            UIAction(title: String(localized: "Photo Library"), musubi: "photo.on.rectangle") { [weak self] _ in self?.onScan(.library) },
        ])
        scan.showsMenuAsPrimaryAction = false
        primary.addAction(UIAction { [weak self] _ in self?.onPrimary() }, for: .primaryActionTriggered)
    }

    func buildCover() {
        cover.contentMode = .scaleAspectFit
        cover.isAccessibilityElement = false
        cover.layer.shadowColor = UIColor.black.cgColor
        cover.layer.shadowOpacity = 0.12
        cover.layer.shadowRadius = 8
        cover.layer.shadowOffset = CGSize(width: 0, height: 6)
        cover.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cover)
        chatBadge.font = .systemFont(ofSize: 13, weight: .bold)
        chatBadge.textColor = .onAccent
        chatBadge.backgroundColor = .accent
        chatBadge.textAlignment = .center
        chatBadge.layer.cornerRadius = 11
        chatBadge.layer.masksToBounds = true
        chatBadge.translatesAutoresizingMaskIntoConstraints = false
        chatBadge.accessibilityIdentifier = "hero-chat-badge"
        addSubview(chatBadge)

        NSLayoutConstraint.activate([
            chatBadge.topAnchor.constraint(equalTo: cover.topAnchor, constant: -2),
            chatBadge.trailingAnchor.constraint(equalTo: cover.trailingAnchor, constant: 4),
            chatBadge.heightAnchor.constraint(equalToConstant: 22),
            chatBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 22),
            card.topAnchor.constraint(equalTo: topAnchor, constant: Self.coverLift),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            column.topAnchor.constraint(equalTo: card.topAnchor),
            column.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            column.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            cover.topAnchor.constraint(equalTo: topAnchor),
            cover.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            cover.widthAnchor.constraint(equalToConstant: Self.coverSide),
            cover.heightAnchor.constraint(equalToConstant: Self.coverSide),
        ])
    }
}
