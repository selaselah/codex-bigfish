import Foundation
import Darwin

public enum ProxyFailure: Error, LocalizedError, Equatable {
    case invalid(String)
    public var errorDescription: String? { if case let .invalid(message) = self { return message }; return nil }
}

public struct UpstreamProxy: Codable, Equatable {
    public enum Kind: String, Codable { case http, socks5 }
    public let kind: Kind
    public let host: String
    public let port: UInt16

    public init(url: String) throws {
        guard url == url.trimmingCharacters(in: .whitespacesAndNewlines),
              !url.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) }),
              let parts = URLComponents(string: url), let kind = Kind(rawValue: parts.scheme ?? ""),
              let host = parts.host, let port = parts.port, (1...65535).contains(port),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/" else {
            throw ProxyFailure.invalid("请输入带端口的本地 HTTP 或 SOCKS5 地址，不支持账号密码。")
        }
        let normalized = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        // No DNS-dependent loopback aliases: the privileged provider connects
        // only to a literal loopback address, never to an arbitrary remote host.
        guard normalized == "127.0.0.1" || normalized == "::1" || normalized == "localhost" else {
            throw ProxyFailure.invalid("首版仅支持 127.0.0.1、::1 或 localhost 上的本地代理。")
        }
        self.kind = kind; self.host = normalized == "localhost" ? "127.0.0.1" : normalized; self.port = UInt16(port)
    }
    public var url: String { "\(kind.rawValue)://\(host.contains(":") ? "[\(host)]" : host):\(port)" }
    // Decoded IPC/provider settings must pass exactly the same validation as UI input.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(Kind.self, forKey: .kind)
        let host = try c.decode(String.self, forKey: .host)
        let port = try c.decode(UInt16.self, forKey: .port)
        try self.init(url: "\(kind.rawValue)://\(host.contains(":") ? "[\(host)]" : host):\(port)")
    }
}

public struct TargetApplication: Codable, Equatable {
    public let bundlePath: String
    public let teamID: String
    public let applicationID: String
    public let codeEngineRoot: String?
    public static let bundleID = "com.openai.codex"
    public static let supportedIDs = [bundleID, "com.google.antigravity", "com.anthropic.claudefordesktop"]
    public init(bundlePath: String, teamID: String, applicationID: String = bundleID, codeEngineRoot: String? = nil) throws {
        let path = URL(fileURLWithPath: bundlePath).standardizedFileURL.path
        guard bundlePath == path, path.hasPrefix("/"), path.hasSuffix(".app"),
              !path.contains("\0"), teamID.count == 10,
              teamID.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }), Self.supportedIDs.contains(applicationID),
              codeEngineRoot == nil || (applicationID == "com.anthropic.claudefordesktop" && codeEngineRoot!.hasPrefix("/") && !codeEngineRoot!.contains("\0") && URL(fileURLWithPath: codeEngineRoot!).standardizedFileURL.path == codeEngineRoot!) else {
            throw ProxyFailure.invalid("应用路径、类型或签名团队无效。")
        }
        self.bundlePath = path; self.teamID = teamID; self.applicationID = applicationID; self.codeEngineRoot = codeEngineRoot
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(bundlePath: c.decode(String.self, forKey: .bundlePath), teamID: c.decode(String.self, forKey: .teamID), applicationID: c.decodeIfPresent(String.self, forKey: .applicationID) ?? Self.bundleID, codeEngineRoot: c.decodeIfPresent(String.self, forKey: .codeEngineRoot))
    }
}

public struct ProxyConfiguration: Codable, Equatable {
    public let schemaVersion: Int
    public let userID: UInt32
    public let upstream: UpstreamProxy
    public let targets: [TargetApplication]
    public var target: TargetApplication { targets[0] }
    private enum CodingKeys: String, CodingKey { case schemaVersion, userID, upstream, target, targets }
    public init(upstream: UpstreamProxy, target: TargetApplication, userID: UInt32 = getuid()) {
        schemaVersion = 1; self.upstream = upstream; self.targets = [target]; self.userID = userID
    }
    public init(upstream: UpstreamProxy, targets: [TargetApplication], userID: UInt32 = getuid()) throws {
        guard !targets.isEmpty, targets.count <= 3, Set(targets.map(\.applicationID)).count == targets.count else { throw ProxyFailure.invalid("请选择一到三个不同的应用。") }
        schemaVersion = 2; self.upstream = upstream; self.targets = targets; self.userID = userID
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let version = try c.decode(Int.self, forKey: .schemaVersion)
        let upstream = try c.decode(UpstreamProxy.self, forKey: .upstream), uid = try c.decode(UInt32.self, forKey: .userID)
        if version == 1 { self.init(upstream: upstream, target: try c.decode(TargetApplication.self, forKey: .target), userID: uid) }
        else if version == 2 { try self.init(upstream: upstream, targets: c.decode([TargetApplication].self, forKey: .targets), userID: uid) }
        else { throw ProxyFailure.invalid("不支持的配置版本。") }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schemaVersion, forKey: .schemaVersion); try c.encode(userID, forKey: .userID); try c.encode(upstream, forKey: .upstream)
        if schemaVersion == 1 { try c.encode(target, forKey: .target) } else { try c.encode(targets, forKey: .targets) }
    }
}

public struct ProcessIdentity: Codable, Equatable {
    public let userID: UInt32
    public let signingID: String
    public let teamID: String
    public let executablePath: String
    public let codeHash: String
    public init(signingID: String, teamID: String, executablePath: String, codeHash: String, userID: UInt32 = getuid()) {
        self.signingID = signingID; self.teamID = teamID; self.executablePath = executablePath; self.codeHash = codeHash; self.userID = userID
    }
}

public enum FlowPolicy {
    public static func shouldProxy(_ identity: ProcessIdentity?, target: TargetApplication, host: String, port: UInt16, userID: UInt32 = getuid()) -> Bool {
        guard let identity, identity.userID == userID, !identity.signingID.isEmpty, identity.teamID == target.teamID, port != 53,
              !isLoopback(host) else { return false }
        if identity.executablePath.hasPrefix(target.bundlePath + "/Contents/") { return true }
        // Desktop downloads its signed Code engine outside Claude.app. Match
        // only its dedicated per-user root and exact vendor signing identity.
        guard target.applicationID == "com.anthropic.claudefordesktop", identity.signingID == "com.anthropic.claude-code",
              let root = target.codeEngineRoot, identity.executablePath.hasPrefix(root + "/") else { return false }
        let relative = String(identity.executablePath.dropFirst(root.count + 1)).split(separator: "/", omittingEmptySubsequences: false)
        return relative.count == 5 && !relative[0].isEmpty && relative[0] != "." && relative[0] != ".." && relative.suffix(4) == ["claude.app", "Contents", "MacOS", "claude"]
    }
    public static func isLoopback(_ host: String) -> Bool {
        let h = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        if h == "localhost" || h.hasSuffix(".localhost") { return true }
        var v4 = in_addr(); var v6 = in6_addr()
        if inet_pton(AF_INET, h, &v4) == 1 { return UInt32(bigEndian: v4.s_addr) >> 24 == 127 }
        if inet_pton(AF_INET6, h, &v6) == 1 {
            let bytes = withUnsafeBytes(of: v6) { Array($0) }
            return bytes == Array(repeating: 0, count: 15) + [1] ||
                (bytes.prefix(12) == Array(repeating: 0, count: 10) + [255, 255] && bytes[12] == 127)
        }
        return false
    }
}
