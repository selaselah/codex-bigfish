/// startVPNTunnel returns before the first asynchronous status change. A stale
/// disconnected snapshot is not a failed start until a transition was observed.
public struct ConnectionTransition {
    public enum State { case invalid, disconnected, connecting, connected, reasserting, disconnecting }
    public enum Result { case waiting, ready, failed }
    private let starting: Bool
    private var progressed = false

    public init(starting: Bool) { self.starting = starting }

    public mutating func observe(_ state: State) -> Result {
        if !starting { return state == .disconnected || state == .invalid ? .ready : .waiting }
        if state == .connected { return .ready }
        if state == .disconnected || state == .invalid { return progressed ? .failed : .waiting }
        progressed = true
        return .waiting
    }
}
