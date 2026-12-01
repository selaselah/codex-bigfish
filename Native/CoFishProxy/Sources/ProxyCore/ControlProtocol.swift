import Foundation

public enum ControlCommand: String, Codable { case status, configure, start, stop, pair, revoke }
public struct ControlRequest: Codable {
    public let version: Int
    public let id: String
    public let command: ControlCommand
    public let proxyURL: String?
    public let codexPath: String?
    public let applicationPaths: [String]?
    public init(id: String = UUID().uuidString, command: ControlCommand, proxyURL: String? = nil, codexPath: String? = nil, applicationPaths: [String]? = nil) {
        version = 1; self.id = id; self.command = command; self.proxyURL = proxyURL; self.codexPath = codexPath; self.applicationPaths = applicationPaths
    }
    public static func decode(_ data: Data) throws -> ControlRequest {
        guard data.count <= 8192 else { throw ProxyFailure.invalid("控制请求过大。") }
        let request = try JSONDecoder().decode(Self.self, from: data)
        guard request.version == 1, UUID(uuidString: request.id) != nil else { throw ProxyFailure.invalid("控制协议版本或请求 ID 无效。") }
        if request.command == .configure {
            let paths = request.applicationPaths ?? request.codexPath.map { [$0] } ?? []
            guard let proxy = request.proxyURL, (1...3).contains(paths.count), Set(paths).count == paths.count,
                  !(request.codexPath != nil && request.applicationPaths != nil), paths.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 4096 }) else { throw ProxyFailure.invalid("配置参数缺失或应用列表无效。") }
            _ = try UpstreamProxy(url: proxy)
        } else if request.proxyURL != nil || request.codexPath != nil || request.applicationPaths != nil { throw ProxyFailure.invalid("此命令不接受配置参数。") }
        return request
    }
}

public struct ControlStatus: Codable {
    public var phase: String
    public var message: String
    public var proxyURL: String
    public var codexPath: String
    public var applicationPaths: [String]
    public var capabilities: [String] = ["tcp", "http-connect", "socks5-connect", "ipv4", "ipv6", "signed-codex-bundle", "multiple-applications", "antigravity", "claude-desktop-code"]
    public init(phase: String, message: String, proxyURL: String, codexPath: String, applicationPaths: [String]? = nil) {
        self.phase = phase; self.message = message; self.proxyURL = proxyURL; self.codexPath = codexPath; self.applicationPaths = applicationPaths ?? [codexPath]
    }
}
public struct ControlResponse: Codable {
    public let version: Int
    public let id: String
    public let ok: Bool
    public let error: String?
    public let status: ControlStatus?
    public init(id: String, ok: Bool, error: String? = nil, status: ControlStatus? = nil) {
        version = 1; self.id = id; self.ok = ok; self.error = error; self.status = status
    }
}

public enum PairingPolicy {
    public static let cofishID = "local.desktop.rebuiltbigfish"
    public static func isCandidate(_ identity: ProcessIdentity) -> Bool {
        identity.signingID == cofishID && !identity.codeHash.isEmpty
    }
    public static func isAllowed(_ identity: ProcessIdentity, pinned: ProcessIdentity?) -> Bool {
        isCandidate(identity) && identity == pinned
    }
}
