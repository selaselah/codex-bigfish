import Foundation
import Darwin

/// Nonblocking, demand-driven loopback socket. One serial queue owns all state.
/// BSD shutdown(SHUT_WR) preserves the other half of long-lived TCP streams.
public final class ProxyTunnel {
    private let queue: DispatchQueue
    private let proxy: UpstreamProxy
    private var handshake: ProxyHandshake
    private var fd: Int32 = -1
    private var reader: DispatchSourceRead?
    private var writer: DispatchSourceWrite?
    private var readerActive = false, writerActive = false
    private var ready = false, closed = false, connecting = false
    private var readEOF = false, writeEOF = false
    private var failure: Error?
    private var timer: DispatchWorkItem?
    private var completion: ((Result<Data, Error>) -> Void)?
    private var readCompletion: ((Data?, Bool, Error?) -> Void)?
    private var writeCompletion: ((Error?) -> Void)?
    private var pending = Data(), offset = 0, finalWrite = false

    public init(proxy: UpstreamProxy, destination: Destination, queue: DispatchQueue) {
        self.queue = queue; self.proxy = proxy; handshake = ProxyHandshake(proxy: proxy, destination: destination)
    }
    public func start(timeout: TimeInterval = 15, completion: @escaping (Result<Data, Error>) -> Void) {
        guard fd < 0, !closed else { completion(.failure(ProxyFailure.invalid("连接已启动或关闭。"))); return }
        self.completion = completion
        fd = socket(proxy.host == "::1" ? AF_INET6 : AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { fail(posixError()); return }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK); _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var one: Int32 = 1; setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        let reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        let writer = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
        let disposal = DispatchGroup(); let descriptor = fd
        disposal.enter(); reader.setCancelHandler { disposal.leave() }
        disposal.enter(); writer.setCancelHandler { disposal.leave() }
        disposal.notify(queue: queue) { close(descriptor) }
        reader.setEventHandler { [weak self] in self?.pumpRead() }
        writer.setEventHandler { [weak self] in self?.pumpWrite() }
        self.reader = reader; self.writer = writer
        let result: Int32
        if proxy.host == "::1" {
            var address = sockaddr_in6(); address.sin6_family = sa_family_t(AF_INET6)
            address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size); address.sin6_port = proxy.port.bigEndian
            inet_pton(AF_INET6, proxy.host, &address.sin6_addr)
            result = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) } }
        } else {
            var address = sockaddr_in(); address.sin_family = sa_family_t(AF_INET)
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); address.sin_port = proxy.port.bigEndian
            inet_pton(AF_INET, proxy.host, &address.sin_addr)
            result = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        }
        guard result == 0 || errno == EINPROGRESS else { fail(posixError()); return }
        let deadline = DispatchWorkItem { [weak self] in guard let self, !self.ready else { return }; self.fail(ProxyFailure.invalid("代理连接或握手超时。")) }
        timer = deadline; queue.asyncAfter(deadline: .now() + timeout, execute: deadline)
        if result == 0 { beginHandshake() } else { connecting = true; enableWriter() }
    }
    private func beginHandshake() {
        write(handshake.initialMessage) { error in if let error { self.fail(error) } else { self.negotiate() } }
    }
    private func negotiate() {
        read { data, eof, error in
            if let error { self.fail(error); return }
            guard let data, !data.isEmpty else { self.fail(ProxyFailure.invalid("代理在握手期间关闭连接。")); return }
            do {
                switch try self.handshake.receive(data) {
                case .waiting: if eof { self.fail(ProxyFailure.invalid("代理握手回复不完整。")) } else { self.negotiate() }
                case .send(let request): self.write(request) { error in if let error { self.fail(error) } else { self.negotiate() } }
                case .ready(let remainder):
                    self.ready = true; self.timer?.cancel(); self.timer = nil
                    let callback = self.completion; self.completion = nil; callback?(.success(remainder))
                }
            } catch { self.fail(error) }
        }
    }
    public func send(_ data: Data?, final: Bool = false, completion: @escaping (Error?) -> Void) {
        guard ready else { completion(failure ?? ProxyFailure.invalid("代理连接未就绪。")); return }
        write(data ?? Data(), final: final, completion: completion)
    }
    public func receive(completion: @escaping (Data?, Bool, Error?) -> Void) {
        guard ready else { completion(nil, false, failure ?? ProxyFailure.invalid("代理连接未就绪。")); return }
        read(completion)
    }
    private func read(_ completion: @escaping (Data?, Bool, Error?) -> Void) {
        guard !closed, readCompletion == nil else { completion(nil, false, failure ?? ProxyFailure.invalid("连接已关闭或正在读取。")); return }
        if readEOF { queue.async { completion(nil, true, nil) }; return }
        readCompletion = completion
        if !readerActive { readerActive = true; reader?.resume() }
    }
    private func pumpRead() {
        guard !closed, let callback = readCompletion else { return }
        var data = [UInt8](repeating: 0, count: 65536)
        let count = recv(fd, &data, data.count, 0)
        if count < 0 && [EAGAIN, EINTR].contains(errno) { return }
        readCompletion = nil; reader?.suspend(); readerActive = false
        if count < 0 { callback(nil, false, posixError()) }
        else if count == 0 { readEOF = true; callback(nil, true, nil) }
        else { callback(Data(data.prefix(count)), false, nil) }
    }
    private func write(_ data: Data, final: Bool = false, completion: @escaping (Error?) -> Void) {
        guard !closed, !writeEOF, writeCompletion == nil, data.count <= 1024 * 1024 else { completion(failure ?? ProxyFailure.invalid("连接已关闭、正在写入或缓冲过大。")); return }
        pending = data; offset = 0; finalWrite = final; writeCompletion = completion; enableWriter()
    }
    private func enableWriter() { if !writerActive { writerActive = true; writer?.resume() } }
    private func pumpWrite() {
        guard !closed else { return }
        if connecting {
            var code: Int32 = 0; var length = socklen_t(MemoryLayout<Int32>.size)
            if getsockopt(fd, SOL_SOCKET, SO_ERROR, &code, &length) != 0 { fail(posixError()); return }
            guard code == 0 else { fail(NSError(domain: NSPOSIXErrorDomain, code: Int(code))); return }
            connecting = false; writer?.suspend(); writerActive = false; beginHandshake(); return
        }
        guard let callback = writeCompletion else { return }
        var error: Error?
        if offset < pending.count {
            let count = pending.withUnsafeBytes { Darwin.send(fd, $0.baseAddress!.advanced(by: offset), $0.count - offset, 0) }
            if count < 0 && [EAGAIN, EINTR].contains(errno) { return }
            if count <= 0 { error = posixError() } else { offset += count }
        }
        if error == nil && offset < pending.count { return }
        if error == nil && finalWrite {
            if shutdown(fd, SHUT_WR) != 0 { error = posixError() } else { writeEOF = true }
        }
        writeCompletion = nil; pending.removeAll(); offset = 0
        writer?.suspend(); writerActive = false; callback(error)
    }
    private func posixError() -> Error { NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    private func fail(_ error: Error) {
        failure = error; let callback = completion; completion = nil; cancel(); callback?(.failure(error))
    }
    public func cancel() {
        guard !closed else { return }; closed = true
        timer?.cancel(); timer = nil; completion = nil
        let read = readCompletion; let write = writeCompletion; readCompletion = nil; writeCompletion = nil
        pending.removeAll()
        if let reader { if !readerActive { reader.resume() }; reader.cancel() }
        if let writer { if !writerActive { writer.resume() }; writer.cancel() }
        // Close only after both dispatch sources unregister their descriptor.
        self.reader = nil; self.writer = nil; fd = -1
        let error = failure ?? ProxyFailure.invalid("连接已关闭。")
        read?(nil, false, error); write?(error)
    }
}
