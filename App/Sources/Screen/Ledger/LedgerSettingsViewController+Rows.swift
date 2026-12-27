import LedgerAgent
import LedgerDomain
import LedgerPersistence
import LocalAuthentication
import SwiftUI
import UIKit

extension LedgerSettingsViewController {
    func configure(_ cell: UICollectionViewListCell, _ item: Item) {
        let enabled = !content.isReadOnly
        cell.accessories = []
        cell.contentView.alpha = 1
        cell.isAccessibilityElement = false
        cell.accessibilityLabel = nil
        cell.accessibilityValue = nil
        cell.accessibilityTraits = []
        cell.accessibilityIdentifier = nil
        paint(cell, selectable: (content.ownerEditable && item == .settlement) || item == .groupMemory || item == .aiPool)
        switch item {
        case .icon:
            let cover = model.cover
            cell.contentConfiguration = UIHostingConfiguration {
                VStack(spacing: Spacing.s) {
                    LedgerCoverBadge(cover: cover, size: 96)
                    Text("Change Icon").font(.subheadline.weight(.medium))
                        .foregroundStyle(enabled ? Color.accentColor : Color(uiColor: .secondaryLabel))
                }
                .frame(maxWidth: .infinity)
            }.margins(.horizontal, 0).margins(.top, 0).margins(.bottom, Spacing.s)
            cell.configurationUpdateHandler = { cell, state in
                cell.backgroundConfiguration = .clear()
                cell.contentView.alpha = state.isHighlighted ? 0.6 : 1
            }
            describe(cell, String(localized: "Change Icon"), value: LedgerCoverPickerView.label(for: cover), identifier: "ledger-settings-icon")
        case .settlement:
            var configuration = valueRow(String(localized: "Settlement Currency"), enabled: content.ownerEditable)
            configuration.secondaryText = CurrencyPresets.label(content.settlement)
            cell.contentConfiguration = configuration
            cell.accessories = [.disclosureIndicator()]
            describe(cell, String(localized: "Settlement Currency"), value: CurrencyPresets.label(content.settlement))
        case .participant(let id):
            guard let participant = content.participants.first(where: { $0.id == id }) else { return }
            let status = content.statuses[id]
            cell.contentConfiguration = UIHostingConfiguration { LedgerParticipantRow(participant: participant, status: status) }
            if participant.isGuest { cell.accessories = [accessory(guestMenu(participant))] }
        case .memoryNote:
            cell.contentConfiguration = UIHostingConfiguration {
                Text("Only you can see your own memories. Manage them in Settings › Saved Memories.")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.leading, 32 + Spacing.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .memory(let id):
            guard let memory = content.memories.values.joined().first(where: { $0.id == id }) else { return }
            cell.contentConfiguration = UIHostingConfiguration { LedgerMemoryChip(memory: memory).padding(.leading, 32 + Spacing.m) }
            let forget = UIButton(configuration: .plain(), primaryAction: UIAction { [weak self] _ in
                guard let memories = self?.memories else { return }
                Task { await memories.forget(memory) }
            })
            forget.configuration?.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1, scale: .medium))
            forget.configuration?.baseForegroundColor = .secondaryLabel
            forget.accessibilityLabel = String(localized: "Forget \(memory.text)")
            cell.accessories = [accessory(forget)]
        case .note(_, let text):
            var configuration = UIListContentConfiguration.cell()
            configuration.text = text
            configuration.textProperties.color = .systemRed
            cell.contentConfiguration = configuration
        case .timeZone:
            cell.contentConfiguration = valueRow(String(localized: "Time Zone"), enabled: content.ownerEditable)
            cell.accessories = [accessory(timeZoneButton)]
        case .shareLocation:
            cell.contentConfiguration = UIHostingConfiguration { TileRow(String(localized: "Share My Location"), symbol: "location", color: .accentColor) }
            cell.accessories = [accessory(shareSwitch)]
        case .trackDetail:
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(String(localized: "Track Detail"), symbol: "point.bottomleft.forward.to.point.topright.scurvepath", color: .kin)
            }
            cell.accessories = [accessory(trackButton)]
        case .lock:
            cell.contentConfiguration = valueRow(String(localized: "Require Face ID or Passcode"), enabled: true)
            cell.accessories = [accessory(lockSwitch)]
        case .aiPool, .groupMemory:
            configureAssistant(cell, item)
        case .memberDraft, .addMember, .toLedger, .toTrip, .rate, .updateRates, .dateStart, .dateEnd:
            break
        }
    }

    private func configureAssistant(_ cell: UICollectionViewListCell, _ item: Item) {
        if item == .aiPool {
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(String(localized: "Shared AI Points"), symbol: "gift", color: .accentColor, chevron: true)
            }
            describe(cell, String(localized: "Shared AI Points"), value: "", identifier: "ledger-settings-ai-pool")
            return
        }
        cell.contentConfiguration = UIHostingConfiguration {
            TileRow(String(localized: "What Musubi remembers"), symbol: "bookmark", color: .kin, chevron: true)
        }
        describe(cell, String(localized: "What Musubi remembers"), value: "", identifier: "ledger-settings-group-memory")
    }

    func configure(_ cell: SettingsButtonCell, _ item: Item) {
        let enabled = !content.isReadOnly
        paint(cell, selectable: false)
        switch item {
        case .addMember:
            cell.configure(String(localized: "Add Member"), enabled: enabled && !draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) { [weak self] in
                self?.addMember()
            }
        case .toLedger:
            cell.configure(String(localized: "Remove Dates and Convert to Ledger"), color: .systemRed, identifier: "settings-to-ledger", enabled: content.ownerEditable) { [weak self] in
                self?.convertToLedger()
            }
        case .toTrip:
            cell.configure(String(localized: "Add Dates and Convert to Trip"), identifier: "settings-to-trip", enabled: content.ownerEditable) { [weak self] in
                self?.addingDates = true
                self?.setNeedsUpdateProperties()
            }
        case .updateRates:
            cell.configure(String(localized: "Update Rates"), enabled: enabled && !content.fetching && !content.foreign.isEmpty, busy: content.fetching) { [weak self] in
                guard let model = self?.model else { return }
                Task { await model.fetchRates() }
            }
        default:
            break
        }
    }

    func configureDate(_ cell: SettingsControlCell, _ item: Item) {
        paint(cell, selectable: false)
        let isStart = item == .dateStart
        let hasValue = isStart ? (content.dates?.start ?? draftStart) != nil : (content.dates?.end ?? draftEnd) != nil
        cell.title.text = isStart ? String(localized: "Departure") : String(localized: "Return")
        cell.title.textColor = content.ownerEditable ? .label : .secondaryLabel
        cell.setControl(hasValue ? (isStart ? startPicker : endPicker) : (isStart ? startSet : endSet))
    }

    func configureDraft(_ cell: SettingsTextFieldCell) {
        paint(cell, selectable: false)
        cell.field.placeholder = String(localized: "New member's name")
        cell.field.isEnabled = !content.isReadOnly
        if cell.field.text != draftName { cell.field.text = draftName }
        cell.onChange = { [weak self] text in
            self?.draftName = text
            self?.setNeedsUpdateProperties()
        }
        cell.onReturn = { [weak self] in self?.addMember() }
    }

    func configureRate(_ cell: SettingsRateCell, _ currency: String) {
        paint(cell, selectable: false)
        let settlement = content.settlement
        cell.configure(currency: currency, settlement: settlement, rate: content.rates.first { $0.currency == currency }, enabled: !content.isReadOnly)
        cell.onCommit = { [weak self] value in
            guard let model = self?.model, model.settlement == settlement else { return }
            model.setManualRate(currency, value)
        }
    }

    func paint(_ cell: UICollectionViewListCell, selectable: Bool) {
        cell.configurationUpdateHandler = { cell, state in
            var background = UIBackgroundConfiguration.listCell().updated(for: state)
            if !selectable || (!state.isHighlighted && !state.isSelected) { background.backgroundColor = .cardBackground }
            cell.backgroundConfiguration = background
        }
    }

    private func valueRow(_ title: String, enabled: Bool) -> UIListContentConfiguration {
        var configuration = UIListContentConfiguration.valueCell()
        configuration.text = title
        configuration.textProperties.color = enabled ? .label : .secondaryLabel
        return configuration
    }

    private func describe(_ cell: UICollectionViewListCell, _ label: String, value: String, identifier: String? = nil) {
        cell.isAccessibilityElement = true
        cell.accessibilityLabel = label
        cell.accessibilityValue = value
        cell.accessibilityTraits = .button
        cell.accessibilityIdentifier = identifier
    }

    private func accessory(_ view: UIView) -> UICellAccessory {
        .customView(configuration: .init(customView: view, placement: .trailing()))
    }

    private func guestMenu(_ participant: Participant) -> UIButton {
        let button = UIButton.capsule(.kin)
        button.configuration?.image = MusubiIcon.uiImage(for: "ellipsis")
        button.configuration?.contentInsets = NSDirectionalEdgeInsets(top: Spacing.xs, leading: Spacing.xs, bottom: Spacing.xs, trailing: Spacing.xs)
        button.accessibilityLabel = String(localized: "How \(participant.name) takes part")
        button.showsMenuAsPrimaryAction = true
        button.isEnabled = !content.isReadOnly
        button.menu = UIMenu(children: [UIAction(title: String(localized: "Make Companion")) { [weak self] _ in
            do {
                try AppServices.store.setParticipantGuest(id: participant.id, isGuest: false)
                self?.participantError = nil
            } catch {
                self?.participantError = NetworkFailure.message(error)
            }
            self?.setNeedsUpdateProperties()
        }])
        return button
    }
}

extension LedgerSettingsViewController {
    func setUpControls() {
        for button in [timeZoneButton, trackButton] {
            button.showsMenuAsPrimaryAction = true
            button.configuration?.imagePlacement = .trailing
            button.configuration?.imagePadding = Spacing.xs
            button.configuration?.image = UIImage(systemName: "chevron.up.chevron.down", withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1, scale: .small))
            button.configuration?.baseForegroundColor = .secondaryLabel
            button.configuration?.contentInsets = .zero
        }
        trackButton.accessibilityIdentifier = "trip-footprint-precision"
        shareSwitch.accessibilityIdentifier = "companion-share-toggle"
        shareSwitch.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            CompanionLocations.shared.setSharing(shareSwitch.isOn, ledgerId: model.ledgerId)
            setNeedsUpdateProperties()
        }, for: .valueChanged)
        lockSwitch.accessibilityIdentifier = "ledger-lock-toggle"
        lockSwitch.addAction(UIAction { [weak self] _ in self?.setLocked(self?.lockSwitch.isOn ?? false) }, for: .valueChanged)
    }

    func updateControls() {
        let enabled = !content.isReadOnly
        let start = content.dates?.start ?? draftStart
        let end = content.dates?.end ?? draftEnd
        if let start, startPicker.date != start { startPicker.date = start }
        endPicker.minimumDate = start
        if let end, endPicker.date != end { endPicker.date = end }
        for control in [trackButton, shareSwitch] as [UIControl] { control.isEnabled = enabled }
        for control in [startPicker, endPicker, startSet, endSet, timeZoneButton] as [UIControl] { control.isEnabled = content.ownerEditable }

        let zone = content.timeZone
        timeZoneButton.configuration?.title = PlanFormView.zoneName(zone)
        timeZoneButton.menu = UIMenu(options: .singleSelection, children: Array(Set(PlanFormView.zones + [zone, TimeZone.current.identifier])).sorted().map { identifier in
            UIAction(title: PlanFormView.zoneName(identifier), state: identifier == zone ? .on : .off) { [weak self] _ in self?.model.setTimeZone(identifier) }
        })

        let chosen = content.trackChosen
        trackButton.configuration?.title = chosen?.title ?? String(localized: "Follow Settings")
        let follow = UIAction(title: String(localized: "Follow Settings (\(content.trackGlobal.title))"), state: chosen == nil ? .on : .off) { [weak self] _ in
            self?.setTrack(nil)
        }
        trackButton.menu = UIMenu(options: .singleSelection, children: [follow] + TrackPrecision.allCases.map { precision in
            UIAction(title: precision.title, state: chosen == precision ? .on : .off) { [weak self] _ in self?.setTrack(precision) }
        })

        if shareSwitch.isOn != content.sharing { shareSwitch.setOn(content.sharing, animated: true) }
        if lockSwitch.isOn != content.locked { lockSwitch.setOn(content.locked, animated: true) }
        lockSwitch.isEnabled = !content.authenticating && !lockChanging
    }

    func datePicker(_ identifier: String, onPick: @escaping (Date) -> Void) -> UIDatePicker {
        let picker = UIDatePicker()
        picker.datePickerMode = .date
        picker.preferredDatePickerStyle = .compact
        picker.accessibilityIdentifier = identifier
        picker.addAction(UIAction { _ in onPick(picker.date) }, for: .valueChanged)
        return picker
    }

    func setButton(_ identifier: String, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(configuration: .plain(), primaryAction: UIAction(title: String(localized: "Set")) { _ in action() })
        button.configuration?.contentInsets = .zero
        button.accessibilityIdentifier = identifier
        return button
    }

    func pickStart(_ date: Date) {
        if let dates = content.dates {
            model.setDates((date, max(dates.end, date)))
        } else {
            draftStart = date
            draftEnd = draftEnd.map { max($0, date) }
            commitDraftDates()
        }
    }

    func pickEnd(_ date: Date) {
        if let dates = content.dates {
            model.setDates((dates.start, date))
        } else {
            draftEnd = date
            commitDraftDates()
        }
    }

    private func commitDraftDates() {
        if let start = draftStart, let end = draftEnd {
            model.setDates((start, end))
            addingDates = false
            draftStart = nil
            draftEnd = nil
        }
        setNeedsUpdateProperties()
    }

    private func setTrack(_ precision: TrackPrecision?) {
        FootprintRecorder.shared.settings.trips[model.ledgerId] = precision
    }

    private func setLocked(_ enabled: Bool) {
        lockChanging = true
        setNeedsUpdateProperties()
        Task {
            do {
                _ = try await LedgerAccess.shared.setProtected(enabled, for: model.ledgerId)
                lockError = nil
            } catch let failure as LAError where [.userCancel, .systemCancel, .appCancel].contains(failure.code) {
                lockError = nil
            } catch {
                lockError = NetworkFailure.message(error)
            }
            lockChanging = false
            setNeedsUpdateProperties()
        }
    }

    func addMember() {
        guard !draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            try AppServices.store.addParticipant(ledgerId: model.ledgerId, name: draftName)
            draftName = ""
            participantError = nil
        } catch {
            participantError = NetworkFailure.message(error)
        }
        setNeedsUpdateProperties()
    }

    func convertToLedger() {
        guard content.planCount > 0 else { return model.setDates(nil) }
        let alert = UIAlertController(title: String(localized: "This trip has \(content.planCount) plans"),
                                      message: String(localized: "Plans are hidden once it's a ledger. Adding dates back restores them."), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Convert to Ledger"), style: .destructive) { [weak self] _ in self?.model.setDates(nil) })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(alert, animated: true)
    }

    func chooseCover() {
        let model = model
        let host = UIHostingController(rootView: LedgerCoverPickerView(selection: model.cover) { model.setCover($0) })
        host.view.backgroundColor = .pageBackground
        host.sheetPresentationController?.detents = [.medium(), .large()]
        present(host, animated: true)
    }

    func chooseSettlement() {
        let model = model
        let host = UIHostingController(rootView: NavigationStack {
            CurrencyPickerView(selection: Binding(get: { model.settlement }, set: { model.setSettlement($0) }))
        })
        host.view.backgroundColor = .pageBackground
        present(host, animated: true)
    }
}
