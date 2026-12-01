import Foundation
import Darwin

public struct Destination: Equatable {
    public let host: String
    public let port: UInt16
    public init(host: String, port: UInt16) throws {
        let value = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard !value.isEmpty, value.utf8.count <= 253, port > 0,
              value.unicodeScalars.allSatisfy({ $0.isASCII && $0.value > 32 && $0.value < 127 }),
              !value.contains(where: { "/\\@?#%".contains($0) }) else { throw ProxyFailure.invalid("目标地址无效。") }
        var address = in6_addr()
        guard !value.contains(":") || inet_pton(AF_INET6, value, &address) == 1 else { throw ProxyFailure.invalid("IPv6 地址无效。") }
        self.host = value; self.port = port
    }
    public var authority: String { "\(host.contains(":") ? "[\(host)]" : host):\(port)" }
    public var socksAddress: Data {
        var v4 = in_addr(); var v6 = in6_addr(); var bytes: [UInt8]
        if inet_pton(AF_INET, host, &v4) == 1 { bytes = [1] + withUnsafeBytes(of: v4) { Array($0) } }
        else if inet_pton(AF_INET6, host, &v6) == 1 { bytes = [4] + withUnsafeBytes(of: v6) { Array($0) } }
        else { bytes = [3, UInt8(host.utf8.count)] + Array(host.utf8) }
        bytes += [UInt8(port >> 8), UInt8(port & 255)]; return Data(bytes)
    }
}

/// Incremental parsers retain payload following CONNECT/BND.ADDR. No tunnel
/// application data is inspected or logged once negotiation has completed.
public struct ProxyHandshake {
    public enum Progress: Equatable { case waiting, send(Data), ready(Data) }
    private enum Phase { case socksGreeting, socksConnect, http, complete }
    private var phase: Phase
    private var bytes = [UInt8]()
    private let destination: Destination
    public let initialMessage: Data
    public init(proxy: UpstreamProxy, destination: Destination) {
        self.destination = destination
        if proxy.kind == .socks5 {
            phase = .socksGreeting; initialMessage = Data([5, 1, 0])
        } else {
            phase = .http
            initialMessage = Data("CONNECT \(destination.authority) HTTP/1.1\r\nHost: \(destination.authority)\r\n\r\n".utf8)
        }
    }
    public mutating func receive(_ data: Data) throws -> Progress {
        guard phase != .complete else { throw ProxyFailure.invalid("代理握手已完成。") }
        bytes += data
        switch phase {
        case .socksGreeting:
            guard bytes.count >= 2 else { return .waiting }
            guard bytes == [5, 0] else { throw ProxyFailure.invalid("SOCKS5 代理拒绝无认证连接。") }
            bytes.removeAll(); phase = .socksConnect
            return .send(Data([5, 1, 0]) + destination.socksAddress)
        case .socksConnect:
            guard bytes.count >= 4 else { return .waiting }
            guard bytes[0] == 5, bytes[1] == 0, bytes[2] == 0 else { throw ProxyFailure.invalid("SOCKS5 CONNECT 失败。") }
            let addressLength: Int
            switch bytes[3] {
            case 1: addressLength = 4
            case 4: addressLength = 16
            case 3:
                guard bytes.count >= 5 else { return .waiting }
                guard bytes[4] > 0 else { throw ProxyFailure.invalid("SOCKS5 回复地址为空。") }
                addressLength = 1 + Int(bytes[4])
            default: throw ProxyFailure.invalid("SOCKS5 回复地址类型无效。")
            }
            let size = 4 + addressLength + 2
            guard bytes.count >= size else { return .waiting }
            phase = .complete; return .ready(Data(bytes.dropFirst(size)))
        case .http:
            let marker: [UInt8] = [13, 10, 13, 10]
            let end = bytes.indices.first { i in i + 4 <= bytes.count && Array(bytes[i..<(i+4)]) == marker }
            guard let end else {
                guard bytes.count <= 16384 else { throw ProxyFailure.invalid("HTTP 代理响应头过长。") }
                return .waiting
            }
            guard end + 4 <= 16384, let header = String(bytes: bytes.prefix(end), encoding: .ascii),
                  let first = header.components(separatedBy: "\r\n").first else { throw ProxyFailure.invalid("HTTP 代理响应头无效。") }
            let parts = first.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 2, ["HTTP/1.0", "HTTP/1.1"].contains(String(parts[0])),
                  parts[1].count == 3, let status = Int(parts[1]), (200...299).contains(status) else { throw ProxyFailure.invalid("HTTP CONNECT 被代理拒绝。") }
            phase = .complete; return .ready(Data(bytes.dropFirst(end + 4)))
        case .complete: throw ProxyFailure.invalid("代理握手已完成。")
        }
    }
}
