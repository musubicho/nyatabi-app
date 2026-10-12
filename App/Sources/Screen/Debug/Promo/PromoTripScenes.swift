#if DEBUG
import AVKit
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

extension PromoScene {
    static let tripScenes: [PromoScene] = [ep1Invite, ep1InviteGuest, ep3Recap, fullJourney]

    static let ep1Invite = PromoScene(id: "ep1-invite", stage: .upcoming, beat: 6, screen: .custom { director in
        TripView.remember(.travel, ledgerId: director.cast.trip.id)
        director.push(LedgerViewController(ledger: director.cast.trip), animated: false)
        return InviteViewController(ledger: director.cast.trip)
    }) { director in
        guard let invite = director.require(director.top as? InviteViewController, "the Invite page is not on top") else { return }
        let model = invite.rootView.model
        guard await director.until(seconds: 2, { model.inviteURL != nil }) else { return director.fail("the invitation was not prepared") }
        let phones = [
            PromoNearby.Phone(id: "alex-iphone", name: PromoContent.current.phones.alex, actor: PromoSeed.alexActor, person: director.cast.alex, appears: 0),
            PromoNearby.Phone(id: "sam-iphone", name: PromoContent.current.phones.sam, actor: PromoSeed.samActor, person: director.cast.sam, appears: 1.4),
        ]
        guard await PromoNearby.approach(phones, model: model, director) else { return }
        director.mark("receipt")
        await director.wait(0.7)
        director.tap(at: PromoNearby.backButton(director), "back") { director.navigation.popViewController(animated: true) }
        guard let trip = await PromoLedger.pushed(LedgerViewController.self, director) else { return }
        guard await director.until(seconds: 2, { trip.groupChat != nil }) else { return director.fail("the trip has no group chat after the invite") }
        director.mark("members-shown")
        await director.wait(1)
    } setup: { store, cast in
        try PromoInvite.leave(store, ledgerId: cast.trip.id, actors: [PromoSeed.alexActor, PromoSeed.samActor])
    }

    static let ep3Recap = PromoScene(id: "ep3-recap", stage: .finished, beat: 7, screen: .custom { director in
        TripView.remember(.overview, ledgerId: director.cast.trip.id)
        let ledger = LedgerViewController(ledger: director.cast.trip)
        PromoRecap.opening = Task { await PromoRecapSheet.open(ledger, director) }
        return ledger
    }) { director in
        guard let opening = director.require(PromoRecap.opening, "the recap sheet never started opening"), let sheet = await opening.value,
              director.require(PromoRecap.rendered, "the recap was not rendered") != nil,
              let studio = director.require(PromoRecap.studio, "the recap sheet has no studio") else { return }
        guard await director.until(seconds: 6, { studio.preview != nil && !studio.loadingPhotos }) else { return director.fail("the recap preview never loaded") }
        guard studio.board.photoCount == PromoRecap.expectedPhotos else {
            return director.fail("the recap sheet placed \(studio.board.photoCount) of \(PromoRecap.expectedPhotos) photos")
        }
        await director.wait(0.4)
        let frame = sheet.view.convert(sheet.view.bounds, to: nil)
        director.tap(at: CGPoint(x: frame.midX, y: frame.maxY - sheet.view.safeAreaInsets.bottom - Spacing.s - 26), "make") { studio.generate() }
        guard case .finished(let url) = studio.phase else { return director.fail("the recap did not open the rendered video") }
        await director.wait(0.9)
        let player = AVPlayerViewController()
        player.player = AVPlayer(url: url)
        player.showsPlaybackControls = false
        player.modalPresentationStyle = .fullScreen
        director.tap(at: CGPoint(x: frame.midX, y: frame.minY + 308), "fullscreen") {
            sheet.present(player, animated: true) { player.player?.play() }
        }
        guard await director.until(seconds: 2, { player.view.window != nil && !player.isBeingPresented }) else {
            return director.fail("the full-screen player did not open")
        }
        director.mark("recap-playing")
        director.mark("receipt")
        await director.wait(4.6)
    } setup: { store, cast in
        try PromoTrail.seed(store, trip: cast.trip, stage: .finished)
    } prepare: { director in
        await PromoRecap.render(director)
    }

    static let fullJourney = PromoScene(id: "full-journey", stage: .upcoming, beat: 7, screen: .trip(.travel)) { director in
        guard let ledger = director.require(director.top as? LedgerViewController, "the upcoming trip is not on top") else { return }
        let days = (0..<5).compactMap { PromoSeed.tripDay($0, stage: .upcoming) }
        guard days.count == 5 else { return director.fail("the trip has no dates") }
        await PromoNearby.scrollJourney(ledger, days: days, over: 5.5, director)
        director.mark("journey-scrolled")
        director.mark("receipt")
    } warm: { director in
        await PromoNearby.warmJourney(director)
    }
}

@MainActor
enum PromoNearby {
    struct Phone {
        var id: String
        var name: String
        var actor: EntityID
        var person: Participant
        var appears: TimeInterval
    }

    static func approach(_ phones: [Phone], model: InviteModel, _ director: PromoDirector) async -> Bool {
        var touched: Set<String> = []
        var joined: Set<String> = []
        var failure: String?
        await PromoFrames.run { elapsed, _ in
            var peers = model.nearby.peers
            for phone in phones where elapsed >= phone.appears {
                let local = elapsed - phone.appears
                if !peers.contains(where: { $0.id == phone.id }) {
                    peers.append(NearbyChannel.Peer(id: phone.id, name: phone.name, deviceId: phone.actor))
                }
                guard let index = peers.firstIndex(where: { $0.id == phone.id }) else { continue }
                peers[index].connected = local >= 0.35
                if local >= 0.35 { peers[index].distance = distance(at: local) }
            }
            model.nearby.debugSet(peers)
            for phone in phones where elapsed - phone.appears >= 2.1 && !touched.contains(phone.id) {
                touched.insert(phone.id)
                director.mark("touch")
                model.nearby.onTouch?(phone.id)
            }
            for phone in phones where elapsed - phone.appears >= 2.6 && !joined.contains(phone.id) {
                joined.insert(phone.id)
                do {
                    try PromoSeed.addMember(director.store, ledgerId: director.cast.trip.id, participantId: phone.person.id, actor: phone.actor)
                } catch {
                    failure = "\(phone.name) could not join: \(error)"
                    return false
                }
                Task {
                    await model.refreshMembers()
                    director.mark("joined")
                }
            }
            return joined.count < phones.count || elapsed < (phones.map(\.appears).max() ?? 0) + 2.9
        }
        if let failure {
            director.fail(failure)
            return false
        }
        guard phones.allSatisfy({ phone in model.nearby.peers.contains { $0.id == phone.id && model.isMember($0) } }) else {
            director.fail("the nearby phones did not show as joined")
            return false
        }
        return true
    }

    static func backButton(_ director: PromoDirector) -> CGPoint {
        let bar = director.navigation.navigationBar
        let frame = bar.convert(bar.bounds, to: nil)
        return CGPoint(x: frame.minX + 36, y: frame.minY + 22)
    }

    static func warmJourney(_ director: PromoDirector) async {
        guard let ledger = director.require(director.top as? LedgerViewController, "the upcoming trip is not on top"),
              await director.until(seconds: 3, { ledger.collectionView?.window != nil }),
              let scrollView = ledger.collectionView else { return director.fail("the trip list never appeared") }
        await director.wait(0.5)
        let start = scrollView.contentOffset
        for _ in 0..<12 {
            let bottom = scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom
            scrollView.contentOffset.y = min(bottom, scrollView.contentOffset.y + scrollView.bounds.height / 2)
            await director.wait(0.35)
        }
        await director.wait(0.8)
        scrollView.contentOffset = start
        await director.wait(0.8)
    }

    static func scrollJourney(_ ledger: LedgerViewController, days: [String], over duration: TimeInterval, _ director: PromoDirector) async {
        guard let scrollView = director.require(ledger.collectionView, "the trip has no list") else { return }
        let bottom = { scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom }
        let ramp = 0.7
        var cruise = max(1, bottom() - scrollView.contentOffset.y) / (duration - ramp)
        var marked = 0
        await PromoFrames.run { elapsed, step in
            let remaining = bottom() - scrollView.contentOffset.y
            cruise = max(cruise, remaining / max(0.8, duration - elapsed - ramp / 2))
            let braking = (2 * cruise / ramp * max(0, remaining)).squareRoot()
            let speed = min(elapsed < ramp ? cruise * elapsed / ramp : cruise, max(braking, 40))
            let next = min(bottom(), scrollView.contentOffset.y + speed * step)
            scrollView.contentOffset.y = next
            let top = next + scrollView.adjustedContentInset.top + ExpenseFilterBar.height
            while marked < days.count, let section = ledger.dataSource.snapshot().indexOfSection(.journeyDay(days[marked])),
                  let item = scrollView.numberOfItems(inSection: section) > 0 ? scrollView.layoutAttributesForItem(at: IndexPath(item: 0, section: section)) : nil,
                  item.frame.minY <= top {
                marked += 1
                director.mark("day-\(marked)")
            }
            return next < bottom() - 0.5
        }
        let visibleBottom = scrollView.contentOffset.y + scrollView.bounds.height - scrollView.adjustedContentInset.bottom
        while marked < days.count, let section = ledger.dataSource.snapshot().indexOfSection(.journeyDay(days[marked])),
              let item = scrollView.layoutAttributesForItem(at: IndexPath(item: 0, section: section)), item.frame.minY < visibleBottom {
            marked += 1
            director.mark("day-\(marked)")
        }
        if marked < days.count { director.fail("the Journey stopped at day \(marked) of \(days.count)") }
    }

    private static func distance(at local: TimeInterval) -> Float {
        let progress = min(1, max(0, (local - 0.5) / 1.1))
        let eased = 1 - pow(1 - progress, 2)
        return Float(1.8 - (1.8 - 0.05) * eased)
    }
}

@MainActor
enum PromoRecapSheet {
    static func open(_ ledger: LedgerViewController, _ director: PromoDirector) async -> UIViewController? {
        guard await director.until(seconds: 3, { ledger.view.window != nil && ledger.trail != nil }), let trail = ledger.trail else {
            director.fail("the finished trip has no trail to replay")
            return nil
        }
        ledger.openTrail(.replay)
        let replay = { director.navigation.presentedViewController.flatMap { $0.isBeingPresented ? nil : $0 } }
        guard await director.until(seconds: 2, { replay() != nil }), let replay = replay() else {
            director.fail("the trail replay did not open")
            return nil
        }
        let sheet = UIHostingController(rootView: TrailProLive {
            RecapVideoSheet(trip: trail, summary: RecapVideo.summary(ledger.ledger), style: .solid, pro: BillingModel.shared.isPro)
        })
        replay.present(sheet, animated: true)
        guard await director.until(seconds: 2, { sheet.view.window != nil && !sheet.isBeingPresented }) else {
            director.fail("the recap sheet did not open")
            return nil
        }
        return sheet
    }
}

@MainActor
final class PromoFrames: NSObject {
    private let step: (TimeInterval, TimeInterval) -> Bool
    private var started: CFTimeInterval?
    private var last: CFTimeInterval?
    private var continuation: CheckedContinuation<Void, Never>?

    private init(step: @escaping (TimeInterval, TimeInterval) -> Bool) {
        self.step = step
    }

    static func run(_ step: @escaping (_ elapsed: TimeInterval, _ step: TimeInterval) -> Bool) async {
        let frames = PromoFrames(step: step)
        await withCheckedContinuation { continuation in
            frames.continuation = continuation
            CADisplayLink(target: frames, selector: #selector(tick(_:))).add(to: .main, forMode: .common)
        }
    }

    static func run(for duration: TimeInterval, _ step: @escaping (Double) -> Void) async {
        await run { elapsed, _ in
            let progress = min(1, elapsed / duration)
            step(progress)
            return progress < 1
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        let started = self.started ?? link.timestamp
        self.started = started
        let delta = link.timestamp - (last ?? link.timestamp)
        last = link.timestamp
        guard !step(link.timestamp - started, delta) else { return }
        link.invalidate()
        continuation?.resume()
        continuation = nil
    }
}
#endif
