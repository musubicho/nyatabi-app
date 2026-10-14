import Observation

@Observable
final class PaywallState {
    var stamped: PaywallPage?
    var notice: PaywallNotice?
    var restoring = false
}
