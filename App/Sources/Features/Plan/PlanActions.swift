import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

enum PlanForm {
    @MainActor
    static func present(from presenter: UIViewController, ledger: Ledger, plan: Plan?, date: String?) {
        let store = AppServices.store
        do {
            if plan == nil, try store.writer.read({ try LedgerStore.isLedgerReadOnly($0, ledgerId: ledger.id) }) { throw SyncWriteError.ledgerReadOnly }
            let (places, linked) = try store.writer.read { db in
                (try Place.filter(Column("ledgerId") == ledger.id.description).fetchAll(db),
                 try plan.map { plan in try LedgerStore.fetchLedgerRows(db, ledgerId: ledger.id).filter { $0.planId == plan.id } } ?? [])
            }
            let zone = ledger.timeZone ?? TimeZone.current.identifier
            let base = plan?.draft ?? PlanDraft(ledgerId: ledger.id, kind: .sight, title: "", startDate: date)
            var controller: UIViewController?
            let form = PlanFormView(
                base: base, existing: plan, ledgerTimeZone: zone,
                places: Dictionary(uniqueKeysWithValues: places.map { ($0.id, $0) }), linked: linked,
                trip: ["startsOn": ledger.startsOn, "endsOn": ledger.endsOn, "timeZone": zone].compactMapValues { $0 },
                onCancel: { controller?.dismiss(animated: true) },
                onSave: { draft, place, endPlace in
                    try store.savePlan(id: plan?.id, draft, place: place, endPlace: endPlace)
                    controller?.dismiss(animated: true)
                },
                onDelete: plan.map { plan in {
                    controller?.dismiss(animated: true) { PlanForm.delete(plan) }
                } },
                onAddExpense: plan.map { plan in {
                    controller?.dismiss(animated: true) { ExpenseForm.present(from: presenter, ledger: ledger, plan: plan) }
                } }
            )
            let hosting = UIHostingController(rootView: form)
            controller = hosting
            presenter.present(hosting, animated: true)
        } catch {
            fail(error, on: presenter)
        }
    }

    @MainActor
    static func presentAlternative(from presenter: UIViewController, ledger: Ledger, plan: Plan, alternative: PlanAlternative?) {
        let store = AppServices.store
        do {
            let places = try store.writer.read { try Place.filter(Column("ledgerId") == ledger.id.description).fetchAll($0) }
            let zone = ledger.timeZone ?? TimeZone.current.identifier
            var base = plan.draft
            base.title = ""
            base.placeId = nil
            base.endPlaceId = nil
            base.confirmation = nil
            base.note = nil
            var controller: UIViewController?
            let form = PlanFormView(
                base: alternative?.draft ?? base, existing: nil, ledgerTimeZone: zone,
                places: Dictionary(uniqueKeysWithValues: places.map { ($0.id, $0) }), linked: [],
                trip: ["startsOn": ledger.startsOn, "endsOn": ledger.endsOn, "timeZone": zone].compactMapValues { $0 },
                heading: alternative == nil ? String(localized: "Add Backup") : String(localized: "Edit Backup"),
                onCancel: { controller?.dismiss(animated: true) },
                onSave: { draft, place, endPlace in
                    if let alternative {
                        try store.updatePlanAlternative(id: alternative.id, draft, place: place, endPlace: endPlace)
                    } else {
                        try store.addPlanAlternative(planId: plan.id, draft, place: place, endPlace: endPlace)
                    }
                    controller?.dismiss(animated: true)
                },
                onDelete: alternative.map { alternative in {
                    controller?.dismiss(animated: true) { PlanForm.confirmDeleteAlternative(alternative, on: presenter) }
                } }
            )
            let hosting = UIHostingController(rootView: form)
            controller = hosting
            presenter.present(hosting, animated: true)
        } catch {
            fail(error, on: presenter)
        }
    }

    @MainActor
    static func confirmDeleteAlternative(_ alternative: PlanAlternative, on presenter: UIViewController) {
        let alert = UIAlertController(title: String(localized: "Delete the backup “\(alternative.title)”?"),
                                      message: String(localized: "The plan it belongs to stays."), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Delete"), style: .destructive) { _ in
            do { try AppServices.store.deletePlanAlternative(id: alternative.id) } catch { Toast.show(NetworkFailure.message(error)) }
        })
        presenter.present(alert, animated: true)
    }

    @MainActor
    static func delete(_ plan: Plan) {
        do {
            try AppServices.store.deletePlan(id: plan.id)
            Toast.show(String(localized: "Deleted “\(plan.title)”")) { try AppServices.store.restorePlan(id: plan.id) }
        } catch {
            Toast.show(NetworkFailure.message(error))
        }
    }

    @MainActor
    static func fail(_ error: Error, on presenter: UIViewController) {
        let alert = UIAlertController(title: String(localized: "Couldn't save"), message: NetworkFailure.message(error), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        (presenter.presentedViewController ?? presenter).present(alert, animated: true)
    }
}

extension LedgerViewController {
    func openPlan(_ id: EntityID) {
        guard let plan = plans[id] else { return }
        PlanForm.present(from: self, ledger: ledger, plan: plan, date: nil)
    }

    func addPlan(on date: String?) {
        guard !isReadOnly else { return }
        PlanForm.present(from: self, ledger: ledger, plan: nil, date: date)
    }

    func planSwipeActions(id: EntityID) -> UISwipeActionsConfiguration? {
        guard let plan = plans[id] else { return nil }
        let delete = UIContextualAction(style: .destructive, title: String(localized: "Delete")) { _, _, done in
            PlanForm.delete(plan)
            done(true)
        }
        delete.image = MusubiIcon.uiImage(for: "trash")?.withRenderingMode(.alwaysTemplate)
        let cancel = UIContextualAction(style: .normal, title: plan.canceledAt == nil ? String(localized: "Cancel plan") : String(localized: "Restore")) { [weak self] _, _, done in
            self?.change(id) { try AppServices.store.setPlanCanceled(id: id, plan.canceledAt == nil) }
            done(true)
        }
        cancel.backgroundColor = .kin
        return UISwipeActionsConfiguration(actions: [delete, cancel])
    }

    func planMenu(id: EntityID) -> UIMenu {
        guard let plan = plans[id] else { return UIMenu() }
        var sections: [UIMenuElement] = []
        if plan.startTime != nil {
            sections.append(UIMenu(options: .displayInline, children: [(30, String(localized: "Push Back 30 Minutes")), (60, String(localized: "Push Back 1 Hour"))].map { minutes, title in
                let later = plan.draft.postponed(minutes: minutes)
                let action = UIAction(title: title, musubi: "clock.arrow.circlepath") { [weak self] _ in self?.update(id, later) }
                action.subtitle = later.startTime
                return action
            }))
        }
        var schedule: [UIMenuElement] = []
        if plan.startDate != nil {
            schedule.append(UIAction(title: String(localized: "Change Time…"), musubi: "calendar.badge.clock") { [weak self] _ in self?.openPlan(id) })
            schedule.append(UIMenu(title: String(localized: "Move to Another Day…"), image: MusubiIcon.uiImage(for: "calendar"), children: dayActions(id) { plan.draft.moved(to: $0) }))
            schedule.append(UIAction(title: String(localized: "Move Back to Want to Go"), musubi: "star") { [weak self] _ in self?.update(id, plan.draft.asIdea()) })
            if (alternatives[id]?.count ?? 0) < PlanAlternative.limit {
                schedule.append(UIAction(title: String(localized: "Add Backup"), musubi: "arrow.2.squarepath") { [weak self] _ in self?.addAlternative(to: id) })
            }
        } else {
            schedule.append(UIMenu(title: String(localized: "Schedule for a Day…"), image: MusubiIcon.uiImage(for: "calendar"), children: dayActions(id) { plan.draft.moved(to: $0) }))
        }
        sections.append(UIMenu(options: .displayInline, children: schedule))
        let toggle = plan.canceledAt == nil
            ? UIAction(title: String(localized: "Cancel This Plan"), musubi: "xmark.circle") { [weak self] _ in self?.change(id) { try AppServices.store.setPlanCanceled(id: id, true) } }
            : UIAction(title: String(localized: "Restore"), musubi: "arrow.uturn.backward") { [weak self] _ in self?.change(id) { try AppServices.store.setPlanCanceled(id: id, false) } }
        sections.append(UIMenu(options: .displayInline, children: [
            toggle,
            UIAction(title: String(localized: "Delete"), musubi: "trash", attributes: .destructive) { _ in PlanForm.delete(plan) },
        ]))
        return UIMenu(children: sections)
    }

    private func dayActions(_ id: EntityID, _ change: @escaping (String) -> PlanDraft) -> [UIAction] {
        guard let start = ledger.startsOn, let end = ledger.endsOn, let span = LocalClock.days(from: start, to: end) else { return [] }
        return (0...max(span, 0)).compactMap { offset in
            guard let date = LocalClock.adding(days: offset, to: start), let day = LocalClock.day(date) else { return nil }
            return UIAction(title: "\(DayHeaderView.label(for: day)) · \(TripDayText.day(offset + 1))") { [weak self] _ in
                self?.update(id, change(date))
            }
        }
    }

    private func update(_ id: EntityID, _ draft: PlanDraft) {
        change(id) { try AppServices.store.updatePlan(id: id, draft) }
    }

    private func change(_ id: EntityID, _ write: () throws -> Void) {
        do { try write() } catch { PlanForm.fail(error, on: self) }
    }
}
