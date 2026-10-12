#if DEBUG
import LedgerDomain
import LedgerPersistence
import LedgerSync
import MapKit
import UIKit

extension PromoScene {
    static let mapScenes: [PromoScene] = [ep1Map, ep2Trail, ep2Find, ep3Replay, fullExport]

    static let ep1Map = PromoScene(id: "ep1-map", stage: .upcoming, beat: 6, screen: .custom { PromoJourney.open($0, day: 1) }) { director in
        guard let map = director.require(await PromoJourney.map(director), "the Journey map did not open") else { return }
        await director.wait(0.8)
        for day in 2...3 {
            guard let date = director.require(PromoSeed.tripDay(day, stage: .upcoming), "no date for trip day \(day + 1)"),
                  await PromoJourney.pick(.day(date), on: map, director) else { return }
            await director.wait(1.1)
        }
        guard await PromoJourney.pick(.overview, on: map, director) else { return }
        await director.wait(0.6)
        director.mark("overview")
        director.mark("receipt")
        await director.wait(1.2)
    } setup: { store, cast in
        try PromoTrail.cacheRoutes(store, ledger: cast.trip)
    }

    static let ep2Trail = PromoScene(id: "ep2-trail", stage: .inProgress, beat: 5, screen: .custom { director in
        let screen = PromoJourney.open(director, day: 2)
        let spots = PromoTrail.walk(PromoTrail.live, spacing: 12) + [(PromoTrail.liveAnchor.latitude, PromoTrail.liveAnchor.longitude)]
        PromoJourney.framing = Task { await PromoJourney.frame(director, spots) }
        return screen
    }) { director in
        guard let framing = director.require(PromoJourney.framing, "the live walk framing never started"), await framing.value,
              let map = director.require(await PromoJourney.map(director), "the Journey map did not open") else { return }
        let walked = PromoTrail.walk(PromoTrail.live, spacing: 12)
        director.mark("drawing")
        let start = Date()
        var drawn = 1
        while drawn < walked.count {
            let due = min(walked.count, 1 + Int(Date().timeIntervalSince(start) / 2.0 * Double(walked.count)))
            if due > drawn {
                do {
                    try FootprintRecorder.shared.debugAppend(walked[drawn..<due].enumerated().map { offset, spot in
                        TrackPoint(at: start.addingTimeInterval(Double(drawn + offset) * 20), latitude: spot.latitude, longitude: spot.longitude, accuracy: 10, source: .fine)
                    })
                } catch {
                    return director.fail("the live trail could not be stored: \(error)")
                }
                drawn = due
            }
            await director.wait(1.0 / 30)
        }
        await director.wait(0.3)
        guard await PromoJourney.pick(.overview, on: map, director) else { return }
        await director.wait(0.6)
        guard let sheet = director.require(map.presentedViewController, "no Journey panel"),
              let panel = director.require(sheet.sheetPresentationController, "the Journey panel is not a sheet") else { return }
        director.tap(at: sheet.view.convert(CGPoint(x: sheet.view.bounds.midX, y: 8), to: nil), "panel") {
            panel.animateChanges { panel.selectedDetentIdentifier = .medium }
        }
        await director.wait(0.5)
        do {
            guard try PromoTrail.checkIn(director.store, trip: director.cast.trip) != nil else { return director.fail("the check-in was not recorded") }
        } catch {
            return director.fail("the check-in failed: \(error)")
        }
        director.mark("checked-in")
        director.mark("receipt")
        await director.wait(0.9)
    } setup: { store, cast in
        try PromoTrail.cacheRoutes(store, ledger: cast.trip)
        try PromoTrail.seed(store, trip: cast.trip, stage: .inProgress)
    }

    static let ep2Find = PromoScene(id: "ep2-find", stage: .inProgress, beat: 5, screen: .custom { director in
        PromoCompanions.place(director, at: 0)
        return PromoJourney.open(director, day: 2, companions: true)
    }) { director in
        guard director.require(await PromoJourney.map(director), "the companions map did not open") != nil else { return }
        let walk = Task { await PromoCompanions.walk(director, seconds: 4.2) }
        defer { walk.cancel() }
        await director.wait(1.1)
        director.mark("found")
        director.mark("receipt")
        await director.wait(0.5)
        guard await PromoCompanions.message(director) else { return }
        await director.wait(0.7)
        guard await PromoCompanions.openNotice(director) else { return }
        director.mark("chat")
        await walk.value
    } setup: { store, cast in
        try PromoTrail.cacheRoutes(store, ledger: cast.trip)
        try PromoCompanions.seedChat(trip: cast.trip, me: cast.me, sam: cast.sam)
    }

    static let ep3Replay = PromoScene(id: "ep3-replay", stage: .finished, beat: 7, screen: .trip(.overview)) { director in
        director.mark("receipt")
        await director.wait(0.9)
        guard await PromoReplay.open(director) != nil else { return }
        await director.wait(5)
        director.mark("replayed")
    } setup: { store, cast in
        try PromoTrail.seed(store, trip: cast.trip, stage: .finished)
    }

    static let fullExport = PromoScene(id: "full-export", stage: .finished, beat: 4, screen: .trip(.overview)) { director in
        guard let host = await PromoReplay.open(director) else { return }
        await director.wait(1)
        guard await PromoReplay.export(from: host, director) else { return }
        await director.wait(0.2)
        director.mark("export-shown")
        director.mark("receipt")
        await director.wait(0.6)
    } setup: { store, cast in
        try PromoTrail.seed(store, trip: cast.trip, stage: .finished)
    }
}

@MainActor
enum PromoJourney {
    enum Chip {
        case overview
        case day(String)
    }

    static var framing: Task<Bool, Never>?

    static func open(_ director: PromoDirector, day: Int, companions: Bool = false) -> UIViewController? {
        let trip = director.cast.trip
        guard let date = director.require(PromoSeed.tripDay(day, stage: director.scene.stage), "no date for trip day \(day + 1)") else { return nil }
        TripView.remember(.travel, ledgerId: trip.id)
        let ledger = LedgerViewController(ledger: trip)
        director.push(ledger, animated: false)
        ledger.loadViewIfNeeded()
        ledger.openJourneyMap(date: date, companions: companions)
        return nil
    }

    static func map(_ director: PromoDirector) async -> JourneyMapViewController? {
        let found = { (director.top as? JourneyMapViewController).flatMap { $0.presentedViewController is JourneyMapPanelController ? $0 : nil } }
        guard await director.until(seconds: 3, { found() != nil }) else { return nil }
        return found()
    }

    static func pick(_ chip: Chip, on map: JourneyMapViewController, _ director: PromoDirector) async -> Bool {
        let id = switch chip {
        case .overview: "journey-map-date-overview"
        case .day(let date): "journey-map-date-\(date)"
        }
        guard let button = await director.visible(UIButton.self, id: id, in: map.view) else {
            director.fail("no \(id) chip on the Journey map")
            return false
        }
        if let window = button.window, !window.bounds.contains(button.convert(button.bounds, to: window)),
           let bar = sequence(first: button.superview, next: { $0?.superview }).lazy.compactMap({ $0 as? UIScrollView }).first {
            bar.scrollRectToVisible(button.convert(button.bounds, to: bar).insetBy(dx: -Spacing.l, dy: 0), animated: true)
            await director.wait(0.4)
        }
        if case .overview = chip { director.tap(button, "overview") } else { director.tap(button, "day") }
        return true
    }

    static func frame(_ director: PromoDirector, _ spots: [PromoTrail.Spot]) async -> Bool {
        guard let map = await map(director) else {
            director.fail("the Journey map did not open for framing")
            return false
        }
        guard let mapView = map.view.firstSubview(of: MKMapView.self) else {
            director.fail("no map view on the Journey map")
            return false
        }
        await director.wait(0.2)
        mapView.setVisibleMapRect(rect(spots), edgePadding: UIEdgeInsets(top: 190, left: 48, bottom: 170, right: 48), animated: false)
        return true
    }

    static func rect(_ spots: [PromoTrail.Spot]) -> MKMapRect {
        spots.reduce(MKMapRect.null) { rect, spot in
            rect.union(MKMapRect(origin: MKMapPoint(CLLocationCoordinate2D(latitude: spot.latitude, longitude: spot.longitude)), size: MKMapSize(width: 1, height: 1)))
        }
    }
}

@MainActor
enum PromoCompanions {
    private static var alex: [PromoTrail.Spot] {
        PromoWorld.current == .bangkok ? [(13.7405, 100.5070), (13.7401, 100.5085)] : [(35.0051, 135.7626), (35.0050, 135.7644)]
    }

    private static var sam: [PromoTrail.Spot] {
        PromoWorld.current == .bangkok
            ? [(13.7385, 100.5130), (13.7390, 100.5115), (13.7394, 100.5104), (13.7397, 100.5097)]
            : [(35.0037, 135.7713), (35.0040, 135.7692), (35.0045, 135.7674), (35.0048, 135.7662)]
    }

    static func place(_ director: PromoDirector, at progress: Double) {
        let ledgerId = director.cast.trip.id
        let now = Date()
        let alexSpot = point(on: alex, at: min(1, progress * 4))
        let samSpot = point(on: sam, at: progress)
        CompanionLocations.shared.apply(CompanionUpdate(ledgerId: ledgerId, deviceId: PromoSeed.alexActor, fix: CompanionFix(
            latitude: alexSpot.latitude, longitude: alexSpot.longitude, accuracy: 12, at: now.addingTimeInterval(-185), live: false)))
        CompanionLocations.shared.apply(CompanionUpdate(ledgerId: ledgerId, deviceId: PromoSeed.samActor, fix: CompanionFix(
            latitude: samSpot.latitude, longitude: samSpot.longitude, accuracy: 8, at: now, live: true)))
    }

    static func walk(_ director: PromoDirector, seconds: TimeInterval) async {
        let start = Date()
        while !Task.isCancelled {
            let progress = min(1, Date().timeIntervalSince(start) / seconds)
            place(director, at: progress)
            if progress >= 1 { return }
            await director.wait(1.0 / 30)
        }
    }

    nonisolated static func seedChat(trip: Ledger, me: Participant, sam: Participant) throws {
        let now = Date()
        _ = try AppServices.groupStore.apply(ledgerId: trip.id, prevSeq: 0, messages: [
            message(1, trip: trip, from: me, device: AppServices.actorId, body: PromoContent.current.meetChat.ask, at: now.addingTimeInterval(-26 * 60)),
            message(2, trip: trip, from: sam, device: PromoSeed.samActor, body: PromoContent.current.meetChat.reply, at: now.addingTimeInterval(-21 * 60)),
        ])
    }

    static func message(_ director: PromoDirector) async -> Bool {
        let incoming = message(3, trip: director.cast.trip, from: director.cast.alex, device: PromoSeed.alexActor, body: PromoContent.current.meetChat.incoming, at: Date())
        do {
            _ = try AppServices.groupStore.apply(ledgerId: director.cast.trip.id, prevSeq: 2, messages: [incoming])
        } catch {
            director.fail("the group message was not stored: \(error)")
            return false
        }
        GroupNotices.show(incoming)
        guard await director.until(seconds: 2, { notice?.model?.items.first?.revealed == true }) else {
            director.fail("the group message banner did not drop")
            return false
        }
        director.mark("message")
        return true
    }

    static func openNotice(_ director: PromoDirector) async -> Bool {
        guard let model = notice?.model, let item = model.items.first else {
            director.fail("no group message banner to tap")
            return false
        }
        director.tap(at: CGPoint(x: model.hitFrame.midX, y: model.hitFrame.midY), "notice") { Toast.center.tap(item.id) }
        let chat = { director.navigation.presentedViewController?.presentedViewController as? UINavigationController }
        guard await director.until(seconds: 2, { chat()?.topViewController is GroupChatViewController && chat()?.isBeingPresented == false }) else {
            director.fail("the group chat did not open from the banner")
            return false
        }
        return true
    }

    private static var notice: PassthroughWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).lazy.compactMap { $0 as? PassthroughWindow }.first
    }

    private static func point(on path: [PromoTrail.Spot], at progress: Double) -> PromoTrail.Spot {
        let scaled = progress * Double(path.count - 1)
        let index = min(Int(scaled), path.count - 2)
        let t = scaled - Double(index)
        let a = path[index], b = path[index + 1]
        return (a.latitude + (b.latitude - a.latitude) * t, a.longitude + (b.longitude - a.longitude) * t)
    }

    nonisolated private static func message(_ seq: Int64, trip: Ledger, from person: Participant, device: EntityID, body: String, at: Date) -> GroupMessage {
        GroupMessage(id: EntityID(), ledgerId: trip.id, ordinal: seq, seq: seq, senderUserId: nil, senderDeviceId: device,
                     senderParticipantId: person.id.description, senderName: person.name, kind: .text, body: body, mentions: [], replyTo: nil,
                     images: [], reactions: [:], createdAt: at, editedAt: nil, deletedAt: nil)
    }
}

@MainActor
enum PromoReplay {
    static func open(_ director: PromoDirector) async -> UIViewController? {
        guard let ledger = director.require(director.top as? LedgerViewController, "the finished trip is not on top") else { return nil }
        let card = { ledger.view.firstSubview(of: TrailMapUIView.self).flatMap { $0.isOnScreen ? $0 : nil } }
        guard await director.until(seconds: 3, { card() != nil }), let card = card() else {
            director.fail("no trail card on the finished trip")
            return nil
        }
        let frame = card.convert(card.bounds, to: nil)
        director.tap(at: CGPoint(x: frame.minX + 59, y: frame.maxY - 29), "replay") { ledger.openTrail(.replay) }
        let host = { director.navigation.presentedViewController.flatMap { $0.isBeingPresented ? nil : $0 } }
        guard await director.until(seconds: 2, { host() != nil }), let host = host() else {
            director.fail("the trail replay did not open")
            return nil
        }
        return host
    }

    static func export(from host: UIViewController, _ director: PromoDirector) async -> Bool {
        guard let ledger = director.require(director.top as? LedgerViewController, "the finished trip is not under the replay") else { return false }
        let bounds = host.view.bounds
        let point = CGPoint(x: bounds.maxX - Spacing.l - 22, y: bounds.maxY - host.view.safeAreaInsets.bottom - Spacing.s - 28)
        director.tap(at: point, "export") { ledger.openTrail(.export, from: host) }
        guard await director.until(seconds: 2, { host.presentedViewController.map { !$0.isBeingPresented } ?? false }) else {
            director.fail("the export sheet did not open")
            return false
        }
        return true
    }
}
#endif
