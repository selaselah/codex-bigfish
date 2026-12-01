import XCTest
@testable import ProxyCore

final class PolicyTests: XCTestCase {
    func testProxyValidationAlsoAppliesToDecodedSettings() throws {
        XCTAssertEqual(try UpstreamProxy(url: "http://localhost:7897").url, "http://127.0.0.1:7897")
        XCTAssertEqual(try UpstreamProxy(url: "socks5://[::1]:1080").host, "::1")
        for url in ["http://example.com:7897", "http://127.0.0.1:0", "http://127.0.0.1:65536", "http://u:p@127.0.0.1:7897", "http://127.0.0.1:7897/x", "https://127.0.0.1:7897", "http://127.0.0.1:7897\n", "socks5://127.0.0.1", "http://127.0.0.1:7897?x=1"] {
            XCTAssertThrowsError(try UpstreamProxy(url: url), url)
        }
        for object: [String: Any] in [["kind": "http", "host": "8.8.8.8", "port": 80], ["kind": "socks5", "host": "127.0.0.1", "port": 0]] {
            let data = try JSONSerialization.data(withJSONObject: object)
            XCTAssertThrowsError(try JSONDecoder().decode(UpstreamProxy.self, from: data))
        }
    }
    func testFlowIdentityAndLoopbackExclusions() throws {
        let target = try TargetApplication(bundlePath: "/Applications/ChatGPT.app", teamID: "OPENAI1234")
        let path = target.bundlePath + "/Contents/Resources/codex"
        func identity(_ p: String = "", _ team: String = "OPENAI1234") -> ProcessIdentity {
            ProcessIdentity(signingID: "codex", teamID: team, executablePath: p.isEmpty ? path : p, codeHash: "abcd")
        }
        XCTAssertTrue(FlowPolicy.shouldProxy(identity(), target: target, host: "remote.example", port: 443))
        for value in [nil, identity(path, "OTHER12345"), identity("/usr/bin/ssh"), identity("/Applications/ChatGPT.app.evil/Contents/codex"), identity("/tmp/codex")] {
            XCTAssertFalse(FlowPolicy.shouldProxy(value, target: target, host: "remote.example", port: 443))
        }
        for host in ["localhost", "x.localhost", "127.0.0.1", "127.6.7.8", "::1", "[::1]", "::ffff:127.0.0.1"] {
            XCTAssertFalse(FlowPolicy.shouldProxy(identity(), target: target, host: host, port: 7897), host)
        }
        XCTAssertFalse(FlowPolicy.shouldProxy(identity(), target: target, host: "1.1.1.1", port: 53))
        XCTAssertTrue(FlowPolicy.shouldProxy(identity(), target: target, host: "2001:db8::1", port: 443))
        XCTAssertFalse(FlowPolicy.shouldProxy(identity(), target: target, host: "remote.example", port: 443, userID: 999999))
    }
    func testControlProtocolAndPairingRejectUnknownOrChangedClients() throws {
        let request = ControlRequest(command: .configure, proxyURL: "socks5://127.0.0.1:7897", codexPath: "/Applications/ChatGPT.app")
        XCTAssertEqual(try ControlRequest.decode(JSONEncoder().encode(request)).command, .configure)
        for object: [String: Any] in [
            ["version": 2, "id": request.id, "command": "start"],
            ["version": 1, "id": request.id, "command": "exec"],
            ["version": 1, "id": "bad", "command": "start"],
            ["version": 1, "id": request.id, "command": "start", "proxyURL": "http://127.0.0.1:1"]
        ] { XCTAssertThrowsError(try ControlRequest.decode(JSONSerialization.data(withJSONObject: object))) }
        XCTAssertThrowsError(try ControlRequest.decode(Data(repeating: 32, count: 8193)))
        let approved = ProcessIdentity(signingID: PairingPolicy.cofishID, teamID: "", executablePath: "/Applications/CoFish.app/Contents/MacOS/CoFish", codeHash: "aa")
        XCTAssertFalse(PairingPolicy.isAllowed(approved, pinned: nil))
        XCTAssertTrue(PairingPolicy.isAllowed(approved, pinned: approved))
        let update = ProcessIdentity(signingID: approved.signingID, teamID: "", executablePath: approved.executablePath, codeHash: "bb")
        XCTAssertFalse(PairingPolicy.isAllowed(update, pinned: approved))
        XCTAssertFalse(PairingPolicy.isCandidate(ProcessIdentity(signingID: "evil", teamID: "", executablePath: approved.executablePath, codeHash: "aa")))
    }
    func testConfigurationSchemaIsNotSilentlyUpgraded() throws {
        let target = try TargetApplication(bundlePath: "/Applications/ChatGPT.app", teamID: "OPENAI1234")
        let config = ProxyConfiguration(upstream: try UpstreamProxy(url: "http://127.0.0.1:7897"), target: target)
        let data = try JSONEncoder().encode(config)
        XCTAssertEqual(try JSONDecoder().decode(ProxyConfiguration.self, from: data), config)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]); object["schemaVersion"] = 99
        XCTAssertThrowsError(try JSONDecoder().decode(ProxyConfiguration.self, from: JSONSerialization.data(withJSONObject: object)))
    }
    func testMultipleAppsAndLegacyMigration() throws {
        let codex = try TargetApplication(bundlePath: "/Applications/ChatGPT.app", teamID: "OPENAI1234")
        let google = try TargetApplication(bundlePath: "/Applications/Antigravity.app", teamID: "EQHXZ8M8AV", applicationID: "com.google.antigravity")
        let root = "/Users/test/Library/Application Support/Claude/claude-code"
        let claude = try TargetApplication(bundlePath: "/Applications/Claude.app", teamID: "Q6L2SF6YDW", applicationID: "com.anthropic.claudefordesktop", codeEngineRoot: root)
        let config = try ProxyConfiguration(upstream: UpstreamProxy(url: "socks5://127.0.0.1:7897"), targets: [codex, google, claude])
        XCTAssertEqual(try JSONDecoder().decode(ProxyConfiguration.self, from: JSONEncoder().encode(config)), config)
        XCTAssertThrowsError(try ProxyConfiguration(upstream: config.upstream, targets: []))
        XCTAssertThrowsError(try ProxyConfiguration(upstream: config.upstream, targets: [google, google]))
        let old = Data("{\"schemaVersion\":1,\"userID\":501,\"upstream\":{\"kind\":\"http\",\"host\":\"127.0.0.1\",\"port\":7897},\"target\":{\"bundlePath\":\"/Applications/ChatGPT.app\",\"teamID\":\"OPENAI1234\"}}".utf8)
        XCTAssertEqual(try JSONDecoder().decode(ProxyConfiguration.self, from: old).targets, [codex])
        func matches(_ path: String, _ signing: String = "com.anthropic.claude-code", _ team: String = "Q6L2SF6YDW") -> Bool {
            FlowPolicy.shouldProxy(ProcessIdentity(signingID: signing, teamID: team, executablePath: path, codeHash: "a"), target: claude, host: "api.example", port: 443)
        }
        XCTAssertTrue(matches(root + "/2.1.1/claude.app/Contents/MacOS/claude"))
        for path in [root + ".evil/2.1.1/claude.app/Contents/MacOS/claude", root + "/2.1.1/node", "/opt/homebrew/bin/claude", "/usr/bin/ssh"] { XCTAssertFalse(matches(path), path) }
        XCTAssertFalse(matches(root + "/2.1.1/claude.app/Contents/MacOS/claude", "node"))
        XCTAssertFalse(matches(root + "/2.1.1/claude.app/Contents/MacOS/claude", "com.anthropic.claude-code", "OTHER12345"))
        let request = ControlRequest(command: .configure, proxyURL: config.upstream.url, applicationPaths: config.targets.map(\.bundlePath))
        XCTAssertEqual(try ControlRequest.decode(JSONEncoder().encode(request)).applicationPaths?.count, 3)
        let ambiguous = ControlRequest(command: .configure, proxyURL: config.upstream.url, codexPath: codex.bundlePath, applicationPaths: [google.bundlePath])
        XCTAssertThrowsError(try ControlRequest.decode(JSONEncoder().encode(ambiguous)))
    }
}
