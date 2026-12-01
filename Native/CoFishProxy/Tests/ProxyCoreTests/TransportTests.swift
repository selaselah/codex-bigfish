import XCTest
import Network
@testable import ProxyCore

private final class LoopbackProxy {
    let queue = DispatchQueue(label: "CoFishProxy.test.fixture")
    let listener: NWListener
    var connections: [NWConnection] = []
    init(ready: XCTestExpectation, handler: @escaping (NWConnection, DispatchQueue) -> Void) throws {
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: p)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.newConnectionHandler = { [weak self] c in
            guard let self else { return }; self.connections.append(c); c.start(queue: self.queue); handler(c, self.queue)
        }
        listener.start(queue: queue)
    }
    func stop() { queue.sync { listener.cancel(); connections.forEach { $0.cancel() }; connections.removeAll() } }
}

final class TransportTests: XCTestCase {
    func testHTTPAndSOCKSTransferBinaryDataAndHalfClose() throws {
        for kind in ["http", "socks5"] { try transfer(kind) }
    }
    private func transfer(_ kind: String) throws {
        let listening = expectation(description: "loopback ready")
        let payload = Data((0..<(1024 * 1024)).map { UInt8($0 % 251) })
        let verified = expectation(description: "proxy observed all bytes and EOF")
        let proxy = try LoopbackProxy(ready: listening) { c, _ in
            func echo() {
                var received = Data()
                func read() {
                    c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, eof, error in
                        XCTAssertNil(error); if let data { received.append(data) }
                        if eof {
                            XCTAssertEqual(received, payload); verified.fulfill()
                            c.send(content: received, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { XCTAssertNil($0) })
                        } else { read() }
                    }
                }
                read()
            }
            if kind == "http" {
                var header = Data()
                func readHeader() {
                    c.receive(minimumIncompleteLength: 1, maximumLength: 1024) { data, _, _, error in
                        XCTAssertNil(error); if let data { header.append(data) }
                        guard header.range(of: Data("\r\n\r\n".utf8)) != nil else { readHeader(); return }
                        XCTAssertTrue(String(decoding: header, as: UTF8.self).hasPrefix("CONNECT fixture.invalid:443 HTTP/1.1"))
                        c.send(content: Data("HTTP/1.1 200 OK\r\n\r\nearly".utf8), completion: .contentProcessed { XCTAssertNil($0); echo() })
                    }
                }
                readHeader()
            } else {
                c.receive(minimumIncompleteLength: 3, maximumLength: 3) { data, _, _, error in
                    XCTAssertNil(error); XCTAssertEqual(data, Data([5, 1, 0]))
                    c.send(content: Data([5, 0]), completion: .contentProcessed { error in
                        XCTAssertNil(error)
                        let expected = Data([5, 1, 0]) + (try! Destination(host: "fixture.invalid", port: 443)).socksAddress
                        c.receive(minimumIncompleteLength: expected.count, maximumLength: expected.count) { data, _, _, error in
                            XCTAssertNil(error); XCTAssertEqual(data, expected)
                            c.send(content: Data([5, 0, 0, 1, 127, 0, 0, 1, 0x12, 0x34]) + Data("early".utf8), completion: .contentProcessed { XCTAssertNil($0); echo() })
                        }
                    })
                }
            }
        }
        wait(for: [listening], timeout: 3); defer { proxy.stop() }
        let port = try XCTUnwrap(proxy.listener.port).rawValue
        let queue = DispatchQueue(label: "CoFishProxy.test.tunnel")
        let tunnel = ProxyTunnel(proxy: try UpstreamProxy(url: "\(kind)://127.0.0.1:\(port)"), destination: try Destination(host: "fixture.invalid", port: 443), queue: queue)
        let finished = expectation(description: "tunnel received complete response and EOF")
        queue.async {
            tunnel.start { result in
                switch result {
                case .failure(let error): XCTFail(error.localizedDescription); finished.fulfill()
                case .success(let extra):
                    var received = extra
                    func read() {
                        tunnel.receive { data, eof, error in
                            if let error { XCTFail(error.localizedDescription); finished.fulfill(); return }
                            if let data { received.append(data) }
                            if eof { XCTAssertEqual(received, Data("early".utf8) + payload); tunnel.cancel(); finished.fulfill() }
                            else { read() }
                        }
                    }
                    read()
                    tunnel.send(payload) { error in XCTAssertNil(error); tunnel.send(nil, final: true) { XCTAssertNil($0) } }
                }
            }
        }
        wait(for: [verified, finished], timeout: 8)
        queue.sync { tunnel.cancel() }
    }
    func testUnresponsiveProxyHasBoundedHandshakeDeadline() throws {
        let listening = expectation(description: "loopback ready")
        let proxy = try LoopbackProxy(ready: listening) { _, _ in }
        wait(for: [listening], timeout: 3); defer { proxy.stop() }
        let queue = DispatchQueue(label: "CoFishProxy.test.timeout")
        let tunnel = ProxyTunnel(proxy: try UpstreamProxy(url: "http://127.0.0.1:\(try XCTUnwrap(proxy.listener.port).rawValue)"), destination: try Destination(host: "fixture.invalid", port: 443), queue: queue)
        let finished = expectation(description: "deadline")
        queue.async { tunnel.start(timeout: 0.15) { result in if case .success = result { XCTFail("Unexpected success") }; finished.fulfill() } }
        wait(for: [finished], timeout: 3); queue.sync { tunnel.cancel() }
    }
    func testConnectionRefusalCannotFallBackToDestination() throws {
        let listening = expectation(description: "loopback ready")
        let proxy = try LoopbackProxy(ready: listening) { c, _ in
            c.receive(minimumIncompleteLength: 1, maximumLength: 1024) { _, _, _, _ in
                c.send(content: Data("HTTP/1.1 403 Forbidden\r\n\r\n".utf8), completion: .contentProcessed { _ in })
            }
        }
        wait(for: [listening], timeout: 3); defer { proxy.stop() }
        let queue = DispatchQueue(label: "CoFishProxy.test.refusal")
        let tunnel = ProxyTunnel(proxy: try UpstreamProxy(url: "http://127.0.0.1:\(try XCTUnwrap(proxy.listener.port).rawValue)"), destination: try Destination(host: "fixture.invalid", port: 443), queue: queue)
        let finished = expectation(description: "refused")
        queue.async { tunnel.start { result in if case .success = result { XCTFail("Unexpected success") }; finished.fulfill() } }
        wait(for: [finished], timeout: 3); queue.sync { tunnel.cancel() }
    }
}
