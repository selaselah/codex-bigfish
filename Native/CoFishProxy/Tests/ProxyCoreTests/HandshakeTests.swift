import XCTest
@testable import ProxyCore

final class HandshakeTests: XCTestCase {
    func testFragmentedHTTPAndEarlyPayload() throws {
        let proxy = try UpstreamProxy(url: "http://127.0.0.1:7897")
        let response = Data("HTTP/1.1 200 Connection established\r\nX-Test: yes\r\n\r\n".utf8)
        for cut in 1..<response.count {
            var h = ProxyHandshake(proxy: proxy, destination: try Destination(host: "2001:db8::1", port: 443))
            XCTAssertTrue(String(decoding: h.initialMessage, as: UTF8.self).hasPrefix("CONNECT [2001:db8::1]:443 HTTP/1.1\r\n"))
            XCTAssertEqual(try h.receive(Data(response.prefix(cut))), .waiting)
            XCTAssertEqual(try h.receive(Data(response.dropFirst(cut)) + Data([0, 255, 3])), .ready(Data([0, 255, 3])))
        }
    }
    func testHTTPRejectsRefusalsMalformedAndOversizedHeaders() throws {
        for response in ["HTTP/1.1 407 Authentication required\r\n\r\n", "HTTP/1.1 500 Nope\r\n\r\n", "WHAT 200 OK\r\n\r\n", "HTTP/1.1 2000 Bad\r\n\r\n", String(repeating: "x", count: 16385)] {
            var h = ProxyHandshake(proxy: try UpstreamProxy(url: "http://127.0.0.1:1"), destination: try Destination(host: "x.test", port: 80))
            XCTAssertThrowsError(try h.receive(Data(response.utf8)))
        }
    }
    func testSOCKSAddressFamiliesAndFragmentedReplies() throws {
        let cases: [(String, [UInt8])] = [("1.2.3.4", [1, 1, 2, 3, 4]), ("::1", [4] + Array(repeating: 0, count: 15) + [1]), ("x.test", [3, 6] + Array("x.test".utf8))]
        let reply: [UInt8] = [5, 0, 0, 3, 6] + Array("b.test".utf8) + [0x01, 0xbb]
        for (host, address) in cases {
            for cut in 1..<reply.count {
                var h = ProxyHandshake(proxy: try UpstreamProxy(url: "socks5://127.0.0.1:1"), destination: try Destination(host: host, port: 443))
                XCTAssertEqual(h.initialMessage, Data([5, 1, 0]))
                XCTAssertEqual(try h.receive(Data([5])), .waiting)
                XCTAssertEqual(try h.receive(Data([0])), .send(Data([5, 1, 0] + address + [1, 187])))
                XCTAssertEqual(try h.receive(Data(reply.prefix(cut))), .waiting)
                XCTAssertEqual(try h.receive(Data(reply.dropFirst(cut)) + Data("payload".utf8)), .ready(Data("payload".utf8)))
            }
        }
    }
    func testSOCKSRejectsAuthenticationAndConnectFailure() throws {
        var h = ProxyHandshake(proxy: try UpstreamProxy(url: "socks5://127.0.0.1:1"), destination: try Destination(host: "x.test", port: 80))
        XCTAssertThrowsError(try h.receive(Data([5, 2])))
        var second = ProxyHandshake(proxy: try UpstreamProxy(url: "socks5://127.0.0.1:1"), destination: try Destination(host: "x.test", port: 80))
        _ = try second.receive(Data([5, 0])); XCTAssertThrowsError(try second.receive(Data([5, 5, 0, 1])))
        for host in ["host\r\nInjected: yes", "user@host", "[bad:ipv6]", "host/path", ""] { XCTAssertThrowsError(try Destination(host: host, port: 443)) }
    }
}
