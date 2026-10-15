import LedgerDomain
import UIKit

struct GroupPendingSend {
    var body: String
    var origin: ChatSendOrigin
}

extension GroupChatViewController {
    // The draft reaches the timeline a few frames after the composer clears, so the typed text waits in place until its row exists.
    func beginSend(_ body: String, from origin: ChatSendOrigin) {
        guard let window = view.window else { return }
        let snapshot = origin.snapshot
        snapshot.frame = origin.frame
        snapshot.isUserInteractionEnabled = false
        window.addSubview(snapshot)
        pendingSends.append(GroupPendingSend(body: body, origin: origin))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self, weak snapshot] in
            guard let self, let snapshot, let index = pendingSends.firstIndex(where: { $0.origin.snapshot === snapshot }) else { return }
            pendingSends.remove(at: index)
            snapshot.removeFromSuperview()
        }
    }

    func claimLandings(_ arrived: [GroupRow]) {
        for row in arrived where row.mine && row.fromThisDevice && row.pictures.isEmpty && row.location == nil {
            guard let index = pendingSends.firstIndex(where: { $0.body == row.body }) else { continue }
            landing[row.id] = pendingSends.remove(at: index).origin
        }
    }

    func land(_ snapshot: NSDiffableDataSourceSnapshot<Int, GroupItem>, timelineChanged: Bool) {
        let arriving = landing
        landing = [:]
        let running = flights
        flights = [:]
        running.values.forEach { $0() }
        collectionView.layoutIfNeeded()
        let before = screenPositions()
        UIView.performWithoutAnimation {
            dataSource.apply(snapshot, animatingDifferences: false)
            alignToBottom()
            scrollToBottom(animated: false)
            collectionView.layoutIfNeeded()
        }
        let offset = collectionView.contentOffset
        for (id, origin) in arriving {
            guard let path = dataSource.indexPath(for: .message(id)),
                  let cancel = flySend(origin, into: collectionView, at: path, risingFrom: offset, arcs: false, completion: { [weak self] in self?.landed(id) })
            else {
                origin.snapshot.removeFromSuperview()
                continue
            }
            flights[id] = cancel
        }
        // The rows rise on the bubble's spring from where they were; a long way down still jumps.
        let rising = glide(from: before, within: collectionView.bounds.height / 2)
        UIView.animate(springDuration: ChatRiseCurve.perceptualDuration, bounce: ChatRiseCurve.bounce, options: [.allowUserInteraction]) {
            rising.forEach { $0.transform = .identity }
        }
        if flights.isEmpty { renderHolds.remove(.flight) } else { holdRender(.flight) }
        finishRender(timelineChanged: timelineChanged)
    }

    func cancelFlights() {
        for cancel in Array(flights.values) { cancel() }
    }

    func abandonSends() {
        cancelFlights()
        pendingSends.forEach { $0.origin.snapshot.removeFromSuperview() }
        pendingSends = []
        landing = [:]
    }

    private func landed(_ id: EntityID) {
        guard flights.removeValue(forKey: id) != nil else { return }
        if flights.isEmpty { releaseRender(.flight) }
    }
}
