import AppKit
import NetworkExtension
import SystemExtensions
import ProxyCore

@MainActor
final class ProxyController: NSObject, OSSystemExtensionRequestDelegate {
    var proxyURL = "socks5://127.0.0.1:7897"
    var applicationPaths = ["/Applications/ChatGPT.app"]
    var codexPath: String { applicationPaths.first ?? "" }
    var phase = "stopped", message = "未开启", busy = false
    private(set) var pinned: ProcessIdentity?
    private var activation: CheckedContinuation<Void, Error>?
    private let directory: URL
    private var terminating = false
    var extensionID: String { Bundle.main.bundleIdentifier! + ".ProxyExtension" }
    var status: ControlStatus { ControlStatus(phase: phase, message: message, proxyURL: proxyURL, codexPath: codexPath, applicationPaths: applicationPaths) }

    init(directory: URL) {
        self.directory = directory; super.init()
        // No auto-enable, port test, or VPN preference write on launch.
        if let data = try? Data(contentsOf: directory.appendingPathComponent("configuration.json")),
           let config = try? JSONDecoder().decode(ProxyCore.ProxyConfiguration.self, from: data) {
            proxyURL = config.upstream.url; applicationPaths = config.targets.map(\.bundlePath)
        }
    }
    func handle(_ request: ControlRequest, peer: ProcessIdentity, completion: @escaping (ControlResponse) -> Void) {
        Task {
            do {
                guard !terminating else { throw ProxyFailure.invalid("帮助程序正在退出，请重新打开。") }
                if pinned == nil { pinned = try SecurePairingStore.load() }
                if request.command == .pair {
                    try pair(peer)
                    completion(ControlResponse(id: request.id, ok: true)); return
                }
                guard PairingPolicy.isAllowed(peer, pinned: pinned) else {
                    completion(ControlResponse(id: request.id, ok: false, error: "pairing_required")); return
                }
                switch request.command {
                case .status: if !busy { try await refreshStatus() }
                case .configure:
                    try await configure(proxy: request.proxyURL!, paths: request.applicationPaths ?? [request.codexPath!])
                case .start: try await start()
                case .stop: try await stop()
                case .revoke: try SecurePairingStore.remove(); pinned = nil
                case .pair: break
                }
                completion(ControlResponse(id: request.id, ok: true, status: status))
            } catch {
                completion(ControlResponse(id: request.id, ok: false, error: error.localizedDescription, status: PairingPolicy.isAllowed(peer, pinned: pinned) ? status : nil))
            }
        }
    }
    private func pair(_ peer: ProcessIdentity) throws {
        guard PairingPolicy.isCandidate(peer) else { throw ProxyFailure.invalid("未获授权的控制端。") }
        if PairingPolicy.isAllowed(peer, pinned: pinned) { return }
        guard !busy else { throw ProxyFailure.invalid("请等待当前操作完成。") }
        busy = true; defer { busy = false }
        let alert = NSAlert()
        alert.messageText = "允许 CoFish 管理所选应用的代理？"
        alert.informativeText = "CoFish 可配置、开启和关闭透明 TCP 代理。\n\n\(peer.executablePath)\n\n更新 CoFish 后可能需要重新确认。"
        alert.addButton(withTitle: "允许"); alert.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { throw ProxyFailure.invalid("已取消配对。") }
        try SecurePairingStore.save(peer); pinned = peer
    }
    private func configured() throws -> ProxyCore.ProxyConfiguration {
        try ProxyCore.ProxyConfiguration(upstream: UpstreamProxy(url: proxyURL), targets: applicationPaths.map { try SigningIdentity.target(path: $0) })
    }
    func refreshStatus() async throws {
        guard let manager = try await loadManager() else { phase = "stopped"; message = "未开启"; return }
        updateStatus(manager)
    }
    private func configure(proxy: String, paths: [String]) async throws {
        guard !busy else { throw ProxyFailure.invalid("请等待当前操作完成。") }
        busy = true; defer { busy = false }
        let config = try ProxyCore.ProxyConfiguration(upstream: UpstreamProxy(url: proxy), targets: paths.map { try SigningIdentity.target(path: $0) })
        if let manager = try await loadManager(), ![.disconnected, .invalid].contains(manager.connection.status) {
            let saved = (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration?["configuration"] as? Data
            guard let saved, (try? JSONDecoder().decode(ProxyCore.ProxyConfiguration.self, from: saved)) == config else { throw ProxyFailure.invalid("请先关闭透明代理再修改配置。") }
        }
        let file = directory.appendingPathComponent("configuration.json")
        try JSONEncoder().encode(config).write(to: file, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        proxyURL = config.upstream.url; applicationPaths = config.targets.map(\.bundlePath)
        try await refreshStatus()
    }
    private func activate() async throws {
        try await withCheckedThrowingContinuation { continuation in
            activation = continuation
            let request = OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: extensionID, queue: .main)
            request.delegate = self; OSSystemExtensionManager.shared.submitRequest(request)
        }
    }
    private func start() async throws {
        guard !terminating, !busy else { throw ProxyFailure.invalid("请等待当前操作完成。") }
        busy = true; defer { busy = false }
        let config = try configured()
        let existing = try await loadManager()
        if let existing, existing.connection.status == .connected {
            let saved = (existing.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration?["configuration"] as? Data
            guard let saved, (try? JSONDecoder().decode(ProxyCore.ProxyConfiguration.self, from: saved)) == config else { throw ProxyFailure.invalid("已有不同配置的代理正在运行，请先关闭。") }
            updateStatus(existing); return
        }
        if let existing, ![.disconnected, .invalid].contains(existing.connection.status) { throw ProxyFailure.invalid("代理正在切换状态，请稍后刷新。") }
        phase = "activating"; message = "正在启用代理扩展…"
        var started: NETransparentProxyManager?
        do {
            try await activate()
            guard !terminating else { throw ProxyFailure.invalid("帮助程序正在退出。") }
            let manager = existing ?? NETransparentProxyManager()
            let proto = NETunnelProviderProtocol(); proto.providerBundleIdentifier = extensionID; proto.serverAddress = "CoFish Local Proxy"
            proto.providerConfiguration = ["configuration": try JSONEncoder().encode(config)]
            manager.protocolConfiguration = proto; manager.localizedDescription = "CoFish 透明代理搭档"
            manager.isEnabled = true; manager.isOnDemandEnabled = false; manager.onDemandRules = []
            try await persist(manager); started = manager; try await reload(manager)
            try manager.connection.startVPNTunnel(); phase = "starting"; message = "正在连接…"
            try await waitFor(manager, connected: true)
            updateStatus(manager)
        } catch {
            if let started { started.connection.stopVPNTunnel(); started.isEnabled = false; try? await persist(started) }
            phase = "error"; message = error.localizedDescription; throw error
        }
    }
    private func stop() async throws {
        guard !busy else { throw ProxyFailure.invalid("请等待当前操作完成。") }
        busy = true; defer { busy = false }
        guard let manager = try await loadManager() else { phase = "stopped"; message = "已停止"; return }
        manager.connection.stopVPNTunnel(); manager.isOnDemandEnabled = false; manager.isEnabled = false
        try await persist(manager); phase = "stopping"; message = "正在停止…"
        try await waitFor(manager, connected: false); updateStatus(manager)
    }
    private func waitFor(_ manager: NETransparentProxyManager, connected: Bool) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + (connected ? 40 : 15)
        var transition = ConnectionTransition(starting: connected)
        while ProcessInfo.processInfo.systemUptime < deadline {
            let state: ConnectionTransition.State
            switch manager.connection.status {
            case .connected: state = .connected
            case .connecting: state = .connecting
            case .reasserting: state = .reasserting
            case .disconnecting: state = .disconnecting
            case .disconnected: state = .disconnected
            default: state = .invalid
            }
            switch transition.observe(state) {
            case .ready: return
            case .failed: throw await startFailure(manager)
            case .waiting: break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        if connected { throw await startFailure(manager) }
        throw ProxyFailure.invalid("代理状态切换超时，请刷新状态后确认。")
    }
    private func startFailure(_ manager: NETransparentProxyManager) async -> Error {
        let error: Error? = await withCheckedContinuation { continuation in
            manager.connection.fetchLastDisconnectError { continuation.resume(returning: $0) }
        }
        if let error { return ProxyFailure.invalid("代理扩展启动失败：\(error.localizedDescription)") }
        return ProxyFailure.invalid("代理扩展启动超时，请刷新状态后确认。")
    }
    func terminate() { terminating = true; activation = nil }
    // Host exit intentionally leaves the configured system extension alone.
    private func updateStatus(_ manager: NETransparentProxyManager) {
        if [.connected, .connecting, .reasserting, .disconnecting].contains(manager.connection.status),
           let data = (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration?["configuration"] as? Data,
           let config = try? JSONDecoder().decode(ProxyCore.ProxyConfiguration.self, from: data) {
            proxyURL = config.upstream.url; applicationPaths = config.targets.map(\.bundlePath)
        }
        switch manager.connection.status {
        case .connected: phase = "running"; message = "已开启"
        case .connecting, .reasserting: phase = "starting"; message = "正在连接…"
        case .disconnecting: phase = "stopping"; message = "正在停止…"
        default: phase = "stopped"; message = "已停止"
        }
    }
    private func loadManager() async throws -> NETransparentProxyManager? {
        let identifier = extensionID
        return try await withCheckedThrowingContinuation { continuation in
            NETransparentProxyManager.loadAllFromPreferences { managers, error in
                if let error { continuation.resume(throwing: error); return }
                let own = (managers ?? []).filter { ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == identifier }
                guard own.count <= 1 else { continuation.resume(throwing: ProxyFailure.invalid("发现重复的 CoFish 代理配置，请先在系统设置中移除重复项。")); return }
                continuation.resume(returning: own.first)
            }
        }
    }
    private func persist(_ manager: NETransparentProxyManager) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in manager.saveToPreferences { e in if let e { c.resume(throwing: e) } else { c.resume() } } }
    }
    private func reload(_ manager: NETransparentProxyManager) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in manager.loadFromPreferences { e in if let e { c.resume(throwing: e) } else { c.resume() } } }
    }
    nonisolated func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        Task { @MainActor in phase = "approval_required"; message = "请在系统设置中允许 CoFish 代理扩展。" }
    }
    nonisolated func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        Task { @MainActor in let c = activation; activation = nil
            if result == .completed { c?.resume() } else { c?.resume(throwing: ProxyFailure.invalid("系统要求重启 Mac 后才能完成扩展安装。")) }
        }
    }
    nonisolated func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        Task { @MainActor in let c = activation; activation = nil; c?.resume(throwing: error) }
    }
    nonisolated func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension existing: OSSystemExtensionProperties, withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
        ext.bundleVersion.compare(existing.bundleVersion, options: .numeric) == .orderedAscending ? .cancel : .replace
    }
}
