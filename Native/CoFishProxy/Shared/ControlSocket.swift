import Foundation
import Darwin
import ProxyCore

/// Same-user Unix socket, followed by audit-token/code-hash pairing. Neither
/// a bearer token in argv nor a publicly reachable TCP control port is used.
final class ControlServer {
    typealias Handler = (ControlRequest, ProcessIdentity, @escaping (ControlResponse) -> Void) -> Void
    private let path: String
    private let handler: Handler
    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private let workers = DispatchQueue(label: "CoFishProxy.control", attributes: .concurrent)
    private let slots = DispatchSemaphore(value: 4)
    private(set) var activeConnections = 0
    var activity: (() -> Void)?
    var afterResponse: (() -> Void)?

    static func privateDirectory() throws -> URL {
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/CoFishProxy", isDirectory: true)
        if mkdir(directory.path, 0o700) != 0 && errno != EEXIST { throw ProxyFailure.invalid("无法创建帮助程序数据目录。") }
        var value = stat()
        guard lstat(directory.path, &value) == 0, value.st_uid == getuid(),
              value.st_mode & S_IFMT == S_IFDIR, value.st_mode & 0o777 == 0o700 else {
            throw ProxyFailure.invalid("帮助程序数据目录必须属于当前用户且权限为 0700。")
        }
        return directory
    }
    init(directory: URL, handler: @escaping Handler) { path = directory.appendingPathComponent("control.sock").path; self.handler = handler }
    func start() throws {
        guard fd < 0 else { return }
        var address = sockaddr_un(); address.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { throw ProxyFailure.invalid("本地控制路径过长。") }
        withUnsafeMutableBytes(of: &address.sun_path) { bytes in bytes.initializeMemory(as: UInt8.self, repeating: 0); bytes.copyBytes(from: path.utf8) }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        var existing = stat()
        if lstat(path, &existing) == 0 {
            guard existing.st_uid == getuid(), existing.st_mode & S_IFMT == S_IFSOCK else { throw ProxyFailure.invalid("控制路径已被非本程序的文件占用。") }
            let probe = socket(AF_UNIX, SOCK_STREAM, 0)
            guard probe >= 0 else { throw ProxyFailure.invalid("无法检查本地控制端口。") }
            let active = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(probe, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0 } }
            let failure = errno; close(probe)
            guard !active, failure == ECONNREFUSED else { throw ProxyFailure.invalid("帮助程序已运行，或控制端口不可用。") }
            guard unlink(path) == 0 else { throw ProxyFailure.invalid("无法清理已退出实例的控制端口。") }
        }
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ProxyFailure.invalid("无法建立本地控制端口。") }
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0 } }
        guard bound else { close(fd); fd = -1; throw ProxyFailure.invalid("无法绑定本地控制端口。") }
        guard chmod(path, 0o600) == 0, listen(fd, 4) == 0 else { stop(); throw ProxyFailure.invalid("无法保护本地控制端口。") }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK); _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        let listeningFD = fd
        source.setCancelHandler { close(listeningFD) }
        source.setEventHandler { [weak self] in self?.acceptClient() }; self.source = source; source.resume()
    }
    func stop() {
        let listeningFD = fd; fd = -1
        if let source { source.cancel(); self.source = nil }
        else if listeningFD >= 0 { close(listeningFD) }
        if listeningFD >= 0 { unlink(path) }
    }
    private func acceptClient() {
        let client = accept(fd, nil, nil)
        guard client >= 0 else { return }
        // Darwin accept inherits O_NONBLOCK from the listening socket. The
        // bounded worker uses blocking I/O + SO_RCVTIMEO; otherwise a client
        // verifying our code signature before sending gets an immediate EAGAIN.
        let flags = fcntl(client, F_GETFL, 0)
        guard flags >= 0, fcntl(client, F_SETFL, flags & ~O_NONBLOCK) == 0 else { close(client); return }
        guard slots.wait(timeout: .now()) == .success else { close(client); return }
        activeConnections += 1; activity?()
        workers.async {
            defer {
                close(client); self.slots.signal()
                DispatchQueue.main.async { self.activeConnections -= 1; self.afterResponse?() }
            }
            _ = fcntl(client, F_SETFD, FD_CLOEXEC)
            var noSignal: Int32 = 1; setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
            var timeout = timeval(tv_sec: 2, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            do {
                var uid: uid_t = 0, gid: gid_t = 0
                guard getpeereid(client, &uid, &gid) == 0, uid == getuid() else { throw ProxyFailure.invalid("用户身份不匹配。") }
                var token = audit_token_t(); var size = socklen_t(MemoryLayout<audit_token_t>.size)
                guard getsockopt(client, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0,
                      size == MemoryLayout<audit_token_t>.size else { throw ProxyFailure.invalid("无法验证调用进程。") }
                var buffer = Data(); var chunk = [UInt8](repeating: 0, count: 1024)
                let deadline = ProcessInfo.processInfo.systemUptime + 3
                while !buffer.contains(10) {
                    guard ProcessInfo.processInfo.systemUptime < deadline else { throw ProxyFailure.invalid("请求超时。") }
                    let count = recv(client, &chunk, chunk.count, 0)
                    guard count > 0 else { throw ProxyFailure.invalid("控制请求不完整。") }
                    buffer.append(contentsOf: chunk.prefix(count))
                    guard buffer.count <= 8193 else { throw ProxyFailure.invalid("控制请求过大。") }
                }
                guard buffer.last == 10, !buffer.dropLast().contains(10) else { throw ProxyFailure.invalid("每个连接只接受一条请求。") }
                // Capture the kernel token before reading, but validate code
                // after receiving the bounded frame. The client verifies this
                // helper in parallel; do not race its first send with a close.
                let identity = try SigningIdentity.process(auditToken: withUnsafeBytes(of: token) { Data($0) })
                guard PairingPolicy.isCandidate(identity) else { throw ProxyFailure.invalid("未获授权的控制端。") }
                let request = try ControlRequest.decode(Data(buffer.dropLast()))
                let done = DispatchSemaphore(value: 0)
                // Completion may outlive the socket timeout (e.g. user takes a
                // minute to approve an extension). No late callback can write
                // to an fd that has already been closed/reused.
                let result = LockedResponse()
                DispatchQueue.main.async {
                    guard self.fd >= 0 else { result.store(ControlResponse(id: request.id, ok: false, error: "帮助程序正在退出。")); done.signal(); return }
                    self.handler(request, identity) { response in result.store(response); done.signal() }
                }
                guard done.wait(timeout: .now() + 120) == .success, let response = result.load() else { throw ProxyFailure.invalid("操作仍在等待系统授权，请在 CoFish 中刷新状态。") }
                let data = try JSONEncoder().encode(response) + Data([10]); try self.write(data, to: client)
            } catch {
                NSLog("CoFish Proxy control request failed: %@", error.localizedDescription)
                let response = ControlResponse(id: "", ok: false, error: error.localizedDescription)
                if let data = try? JSONEncoder().encode(response) { try? self.write(data + Data([10]), to: client) }
            }
        }
    }
    private func write(_ data: Data, to socket: Int32) throws {
        try data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let count = send(socket, raw.baseAddress!.advanced(by: offset), raw.count - offset, 0)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw ProxyFailure.invalid("控制响应发送失败。") }; offset += count
            }
        }
    }
}

private final class LockedResponse {
    private let lock = NSLock(); private var response: ControlResponse?
    func store(_ value: ControlResponse) { lock.lock(); defer { lock.unlock() }; response = value }
    func load() -> ControlResponse? { lock.lock(); defer { lock.unlock() }; return response }
}
