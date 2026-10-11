import Foundation
import LedgerDomain
@testable import LedgerSync

extension FakeRelay {
    func groupSend(_ frame: [String: Any], from socket: FakeSocket) {
        let msgId = frame["msgId"] as! String
        let ledger = (frame["ledgerId"] as! String).lowercased()
        if let code = refuseGroupSends { return socket.deliver("error", ["code": code, "msgId": msgId]) }
        guard isMember(socket.device!, ledger) else { return socket.deliver("error", ["code": "NOT_MEMBER", "msgId": msgId]) }
        let message = frame["message"] as! [String: Any]
        var rows = groupRows[ledger, default: []]
        if let known = rows.first(where: { $0["id"] as? String == message["id"] as? String }) {
            return socket.deliver("group.ack", ["msgId": msgId, "id": known["id"]!, "seq": known["seq"]!, "ordinal": known["ordinal"]!])
        }
        let seq = Int64(rows.count + 1)
        let row: [String: Any] = [
            "id": message["id"]!, "ordinal": seq, "seq": seq, "senderUserId": owners[socket.device!] as Any? ?? NSNull(), "senderDeviceId": socket.device!,
            "senderParticipantId": message["participantId"]!, "senderName": message["senderName"]!, "kind": message["kind"]!, "body": message["body"]!,
            "mentions": message["mentions"]!, "replyTo": message["replyTo"]!, "images": message["images"]!, "reactions": [String: Any](),
            "createdAt": 1_790_000_000_000, "editedAt": NSNull(), "deletedAt": NSNull(),
        ]
        rows.append(row)
        groupRows[ledger] = rows
        socket.deliver("group.ack", ["msgId": msgId, "id": row["id"]!, "seq": seq, "ordinal": seq])
        for peer in sockets where peer.subscribed && isMember(peer.device!, ledger) {
            peer.deliver("group", ["ledgerId": ledger, "prevSeq": seq - 1, "messages": [row], "hasMore": false])
        }
    }
}
