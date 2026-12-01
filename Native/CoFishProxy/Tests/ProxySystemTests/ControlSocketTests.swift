import XCTest
import Darwin
import ProxyCore
@testable import ProxySystem

final class ControlSocketTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let path = URL(fileURLWithPath: "/tmp").appendingPathComponent("cfproxy-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return path
    }
    func testSocketProtectsPermissionsAndRejectsUnpairedExecutable() throws {
        let directory = try temporaryDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let server = ControlServer(directory: directory) { _, _, _ in XCTFail("Unrelated test executable reached privileged commands") }
        try server.start(); defer { server.stop() }
        let path = directory.appendingPathComponent("control.sock").path
        let attrs = try FileManager.default.attributesOfItem(atPath: path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let finished = expectation(description: "kernel peer identity rejected")
        DispatchQueue.global().async {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0); defer { close(fd) }
            var address = sockaddr_un(); address.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
            let connected = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
            XCTAssertEqual(connected, 0)
            let request = try! JSONEncoder().encode(ControlRequest(command: .status)) + Data([10])
            _ = request.withUnsafeBytes { send(fd, $0.baseAddress, $0.count, 0) }
            var timeout = timeval(tv_sec: 2, tv_usec: 0); setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            var response = [UInt8](repeating: 0, count: 4096)
            let count = recv(fd, &response, response.count, 0)
            XCTAssertGreaterThan(count, 0)
            if count > 0 {
                let result = try? JSONDecoder().decode(ControlResponse.self, from: Data(response.prefix(count)))
                XCTAssertEqual(result?.ok, false); XCTAssertNil(result?.status)
            }
            finished.fulfill()
        }
        wait(for: [finished], timeout: 4)
    }
    func testExistingFileIsNotUnlinkedAsStaleSocket() throws {
        let directory = try temporaryDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("control.sock")
        try Data("keep".utf8).write(to: path)
        let server = ControlServer(directory: directory) { _, _, _ in XCTFail("Unexpected command") }
        XCTAssertThrowsError(try server.start())
        XCTAssertEqual(try Data(contentsOf: path), Data("keep".utf8))
    }
    func testAlreadyRunningListenerIsNotReplaced() throws {
        let directory = try temporaryDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let first = ControlServer(directory: directory) { _, _, _ in }; try first.start(); defer { first.stop() }
        let second = ControlServer(directory: directory) { _, _, _ in }
        XCTAssertThrowsError(try second.start())
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("control.sock").path))
    }
    func testAdHocCoFishCandidateCarriesKernelVerifiedCodeHashAndUser() throws {
        guard let fixture = ProcessInfo.processInfo.environment["COFISH_PROXY_TEST_CLIENT"] else { throw XCTSkip("Run verify.py to compile the isolated signed fixture") }
        let directory = try temporaryDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let server = ControlServer(directory: directory) { request, identity, reply in
            XCTAssertEqual(request.command, .status)
            XCTAssertEqual(identity.signingID, PairingPolicy.cofishID)
            XCTAssertEqual(identity.userID, getuid())
            XCTAssertEqual(identity.executablePath, URL(fileURLWithPath: fixture).resolvingSymlinksInPath().path)
            XCTAssertGreaterThanOrEqual(identity.codeHash.count, 40)
            XCTAssertFalse(PairingPolicy.isAllowed(identity, pinned: nil))
            reply(ControlResponse(id: request.id, ok: false, error: "pairing_required"))
        }
        try server.start(); defer { server.stop() }
        let finished = expectation(description: "verified CoFish candidate requires pairing")
        DispatchQueue.global().async {
            let task = Process(); let output = Pipe(); task.executableURL = URL(fileURLWithPath: fixture)
            task.arguments = [directory.appendingPathComponent("control.sock").path]; task.standardOutput = output
            do {
                try task.run(); let data = output.fileHandleForReading.readDataToEndOfFile(); task.waitUntilExit()
                XCTAssertEqual(task.terminationStatus, 0)
                let reply = try JSONDecoder().decode(ControlResponse.self, from: data)
                XCTAssertEqual(reply.error, "pairing_required"); XCTAssertFalse(reply.ok)
            } catch { XCTFail(error.localizedDescription) }
            finished.fulfill()
        }
        wait(for: [finished], timeout: 6)
    }
}
