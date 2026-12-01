import XCTest
@testable import ProxyCore

final class ConnectionTransitionTests: XCTestCase {
    func testStaleDisconnectedSnapshotDoesNotCancelStart() {
        var transition = ConnectionTransition(starting: true)
        XCTAssertEqual(transition.observe(.disconnected), .waiting)
        XCTAssertEqual(transition.observe(.disconnected), .waiting)
        XCTAssertEqual(transition.observe(.connecting), .waiting)
        XCTAssertEqual(transition.observe(.connected), .ready)
    }
    func testFastStartMaySkipConnectingSnapshot() {
        var transition = ConnectionTransition(starting: true)
        XCTAssertEqual(transition.observe(.invalid), .waiting)
        XCTAssertEqual(transition.observe(.connected), .ready)
    }
    func testDisconnectAfterStartingIsFailure() {
        var transition = ConnectionTransition(starting: true)
        XCTAssertEqual(transition.observe(.connecting), .waiting)
        XCTAssertEqual(transition.observe(.disconnecting), .waiting)
        XCTAssertEqual(transition.observe(.disconnected), .failed)
    }
    func testStoppingAnAlreadyStoppedProxyCompletes() {
        var transition = ConnectionTransition(starting: false)
        XCTAssertEqual(transition.observe(.connected), .waiting)
        XCTAssertEqual(transition.observe(.disconnecting), .waiting)
        XCTAssertEqual(transition.observe(.disconnected), .ready)
        XCTAssertEqual(transition.observe(.invalid), .ready)
    }
}
