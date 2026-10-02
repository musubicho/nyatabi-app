import LedgerDomain
import LedgerPersistence
import SwiftUI

extension PlanFormView {
    static let zones = ["Asia/Shanghai", "Asia/Tokyo", "Asia/Seoul", "Asia/Taipei", "Asia/Hong_Kong", "Asia/Bangkok", "Asia/Singapore",
                        "Europe/London", "Europe/Paris", "America/Los_Angeles", "America/New_York"]

    func zonePicker(_ label: String, _ selection: Binding<String>) -> some View {
        Picker(label, selection: selection) {
            ForEach(Array(Set(Self.zones + [ledgerTimeZone, selection.wrappedValue])).sorted(), id: \.self) { identifier in
                Text(Self.zoneName(identifier)).tag(identifier)
            }
        }
    }

    func zoneHint(_ identifier: String) -> String? {
        guard let zone = TimeZone(identifier: identifier), let ledger = TimeZone(identifier: ledgerTimeZone) else { return nil }
        let hours = (zone.secondsFromGMT(for: start) - ledger.secondsFromGMT(for: start)) / 3_600
        let name = Self.zoneName(identifier)
        return hours == 0 ? name : hours > 0 ? String(localized: "\(name) · \(abs(hours)) h ahead") : String(localized: "\(name) · \(abs(hours)) h behind")
    }

    static func zoneName(_ identifier: String) -> String {
        TimeZone(identifier: identifier)?.localizedName(for: .shortGeneric, locale: .current) ?? identifier
    }

    func makeDraft() -> PlanDraft {
        var draft = base
        draft.kind = kind
        draft.title = title
        draft.confirmation = confirmation
        draft.note = note
        if !kind.isTransport { draft.endPlaceId = nil }
        guard !isIdea else { return draft.asIdea() }
        let startZone = zone
        let arrivalZone = kind.isTransport ? endZone : zone
        let startTz = TimeZone(identifier: startZone) ?? .current
        draft.startDate = LocalClock.string(start, in: startTz)
        draft.startTime = hasTime ? Self.clock(start, startTz) : nil
        draft.timeZone = startZone == ledgerTimeZone ? nil : startZone
        if hasEnd || kind == .lodging {
            let endTz = TimeZone(identifier: arrivalZone) ?? .current
            draft.endDate = LocalClock.string(end, in: endTz)
            draft.endTime = Self.clock(end, endTz)
            draft.endTimeZone = arrivalZone == startZone ? nil : arrivalZone
        } else {
            (draft.endDate, draft.endTime, draft.endTimeZone) = (nil, nil, nil)
        }
        return draft
    }

    func formDraft() -> PlanFormDraft {
        let draft = makeDraft()
        let placeName = place?.name ?? draft.placeId.flatMap { places[$0] }.map(PlanRowView.name)
        let endName = endPlace?.name ?? draft.endPlaceId.flatMap { places[$0] }.map(PlanRowView.name)
        return PlanFormDraft(kind: draft.kind, title: draft.title, startDate: draft.startDate, startTime: draft.startTime,
                             endDate: draft.endDate, endTime: draft.endTime, timeZone: draft.timeZone, endTimeZone: draft.endTimeZone,
                             confirmation: draft.confirmation, note: draft.note,
                             place: placeName.map { PlaceHint(name: $0) }, endPlace: endName.map { PlaceHint(name: $0) })
    }

    func apply(_ draft: PlanFormDraft) {
        let before = (title, isIdea, start, hasTime, hasEnd, end, confirmation, note)
        defer {
            var changed: Set<String> = []
            if title != before.0 { changed.insert("title") }
            if isIdea != before.1 { changed.insert("schedule") }
            if start != before.2 || hasTime != before.3 { changed.insert("start") }
            if hasEnd != before.4 || end != before.5 { changed.insert("end") }
            if confirmation != before.6 || note != before.7 { changed.insert("more") }
            withAnimation(reduceMotion ? nil : FormAssistantMotion.fade) { highlighted.formUnion(changed) }
        }
        kind = draft.kind
        title = draft.title
        isIdea = draft.startDate == nil
        zone = draft.timeZone ?? ledgerTimeZone
        endZone = draft.endTimeZone ?? zone
        let today = LocalClock.string(.now, in: TimeZone(identifier: zone) ?? .current)
        start = LocalClock.instant(draft.startDate ?? today, draft.startTime ?? "09:00", zone) ?? start
        hasTime = draft.startTime != nil
        hasEnd = draft.endDate != nil
        if let endDate = draft.endDate { end = LocalClock.instant(endDate, draft.endTime ?? "11:00", endZone) ?? end }
        confirmation = draft.confirmation ?? ""
        note = draft.note ?? ""
        showsMore = showsMore || draft.confirmation != nil || draft.note != nil
        Task { @MainActor in
            if let hint = draft.place, hint.name != place?.name {
                place = await PlaceSearch.search(hint: hint, ledgerId: base.ledgerId, occurredAt: start).first ?? place
                withAnimation(reduceMotion ? nil : FormAssistantMotion.fade) { _ = highlighted.insert("place") }
            }
            if let hint = draft.endPlace, hint.name != endPlace?.name {
                endPlace = await PlaceSearch.search(hint: hint, ledgerId: base.ledgerId, occurredAt: end).first ?? endPlace
                withAnimation(reduceMotion ? nil : FormAssistantMotion.fade) { _ = highlighted.insert("endPlace") }
            }
        }
    }

    static func clock(_ date: Date, _ zone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}
