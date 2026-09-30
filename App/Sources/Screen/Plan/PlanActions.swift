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
            controller = UIHostingController(rootView: form)
            presenter.present(controller!, animated: true)
        } catch {
            fail(error, on: presenter)
        }
    }

    @MainActor
    static func delete(_ plan: Plan) {
        do {
            try AppServices.store.deletePlan(id: plan.id)
            Toast.show("已删除「\(plan.title)」") { try AppServices.store.restorePlan(id: plan.id) }
        } catch {
            Toast.show(error.localizedDescription)
        }
    }

    @MainActor
    static func fail(_ error: Error, on presenter: UIViewController) {
        let alert = UIAlertController(title: "没能保存", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        (presenter.presentedViewController ?? presenter).present(alert, animated: true)
    }
}

extension LedgerViewController {
    func openPlan(_ id: EntityID) {
        guard let plan = plans[id] else { return }
        PlanForm.present(from: self, ledger: tripLedger, plan: plan, date: nil)
    }

    func addPlan(on date: String?) {
        guard !isReadOnly else { return }
        PlanForm.present(from: self, ledger: tripLedger, plan: nil, date: date)
    }

    func planSwipeActions(id: EntityID) -> UISwipeActionsConfiguration? {
        guard let plan = plans[id] else { return nil }
        let delete = UIContextualAction(style: .destructive, title: "删除") { _, _, done in
            PlanForm.delete(plan)
            done(true)
        }
        delete.image = UIImage(systemName: "trash")
        let cancel = UIContextualAction(style: .normal, title: plan.canceledAt == nil ? "取消" : "恢复") { [weak self] _, _, done in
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
            sections.append(UIMenu(options: .displayInline, children: [(30, "推迟 30 分钟"), (60, "推迟 1 小时")].map { minutes, title in
                let later = plan.draft.postponed(minutes: minutes)
                let action = UIAction(title: title, image: UIImage(systemName: "clock.arrow.circlepath")) { [weak self] _ in self?.update(id, later) }
                action.subtitle = later.startTime
                return action
            }))
        }
        var schedule: [UIMenuElement] = []
        if plan.startDate != nil {
            schedule.append(UIAction(title: "改时间…", image: UIImage(systemName: "calendar.badge.clock")) { [weak self] _ in self?.openPlan(id) })
            schedule.append(UIMenu(title: "换到其他天…", image: UIImage(systemName: "calendar"), children: dayActions(id) { plan.draft.moved(to: $0) }))
            schedule.append(UIAction(title: "放回「想去」", image: UIImage(systemName: "star")) { [weak self] _ in self?.update(id, plan.draft.asIdea()) })
        } else {
            schedule.append(UIMenu(title: "排进某天…", image: UIImage(systemName: "calendar"), children: dayActions(id) { plan.draft.moved(to: $0) }))
        }
        sections.append(UIMenu(options: .displayInline, children: schedule))
        let toggle = plan.canceledAt == nil
            ? UIAction(title: "取消这项", image: UIImage(systemName: "xmark.circle")) { [weak self] _ in self?.change(id) { try AppServices.store.setPlanCanceled(id: id, true) } }
            : UIAction(title: "恢复", image: UIImage(systemName: "arrow.uturn.backward")) { [weak self] _ in self?.change(id) { try AppServices.store.setPlanCanceled(id: id, false) } }
        sections.append(UIMenu(options: .displayInline, children: [
            toggle,
            UIAction(title: "删除", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in PlanForm.delete(plan) },
        ]))
        return UIMenu(children: sections)
    }

    private func dayActions(_ id: EntityID, _ change: @escaping (String) -> PlanDraft) -> [UIAction] {
        guard let start = tripLedger.startsOn, let end = tripLedger.endsOn, let span = LocalClock.days(from: start, to: end) else { return [] }
        return (0...max(span, 0)).compactMap { offset in
            guard let date = LocalClock.adding(days: offset, to: start), let day = LocalClock.day(date) else { return nil }
            return UIAction(title: "\(DayHeaderView.label(for: day)) · 第\(LedgerHeroView.kanji(offset + 1))日") { [weak self] _ in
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
