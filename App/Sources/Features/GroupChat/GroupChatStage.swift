import LedgerDomain
import LedgerPersistence
import LedgerSync

// Fixed conditions for the UI acceptance catalog: the sample dataset never connects, and Musubi's typing
// only arrive over the socket, so a scenario states them up front instead.
struct GroupChatStage {
    enum Compose {
        case text(String)
        case reply(EntityID)
        case edit(EntityID)
    }

    var me: GroupIdentity?
    var online: Bool?
    var agentReady: Bool?
    var typing: [String] = []
    var compose: Compose?
}
