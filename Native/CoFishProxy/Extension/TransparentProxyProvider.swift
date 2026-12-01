import Foundation
import Network
import NetworkExtension
import ProxyCore

@objc(TransparentProxyProvider)
final class TransparentProxyProvider: NETransparentProxyProvider {
    private let queue = DispatchQueue(label: "CoFishProxy.flows", qos: .utility)
    private var configuration: ProxyCore.ProxyConfiguration?
    private var relays: [UUID: TCPFlowRelay] = [:]
    private var accepting = false
    private var failures = 0
    private var acceptedFlows = 0

    override func startProxy(options: [String: Any]?, completionHandler: @escaping (Error?) -> Void) {
        do {
            guard let proto = protocolConfiguration as? NETunnelProviderProtocol,
                  let settings = proto.providerConfiguration,
                  let data = settings["configuration"] as? Data else {
                throw ProxyFailure.invalid("代理配置缺失。")
            }
            let config = try JSONDecoder().decode(ProxyCore.ProxyConfiguration.self, from: data)
            // The provider independently revalidates the installed application;
            // a caller cannot spoof the team/path in providerConfiguration.
            for target in config.targets {
                guard try SigningIdentity.target(path: target.bundlePath, userID: config.userID) == target else { throw ProxyFailure.invalid("应用签名已变化，请重新选择应用。") }
            }
            let network = NETransparentProxyNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
            network.includedNetworkRules = [NENetworkRule(remoteNetwork: nil, remotePrefix: 0, localNetwork: nil, localPrefix: 0, protocol: .TCP, direction: .outbound)]
            // UDP, DNS and loopback are deliberately outside the first release.
            // No routes, DNS settings or global system proxy settings are set.
            setTunnelNetworkSettings(network) { [self] error in
                self.queue.async {
                    if error == nil {
                        self.configuration = config; self.accepting = true
                        NSLog("CoFish transparent proxy started (TCP only).")
                    }
                    completionHandler(error)
                }
            }
        } catch { NSLog("CoFish transparent proxy start failed: %@", error.localizedDescription); completionHandler(error) }
    }
    override func handleNewFlow(_ flow: NEAppProxyFlow) -> Bool {
        guard let tcp = flow as? NEAppProxyTCPFlow,
              let endpoint = tcp.remoteEndpoint as? NWHostEndpoint,
              let port = UInt16(endpoint.port),
              let destination = try? Destination(host: flow.remoteHostname ?? endpoint.hostname, port: port) else { return false }
        let identity = flow.metaData.sourceAppAuditToken.flatMap { try? SigningIdentity.process(auditToken: $0) }
        return queue.sync {
            guard accepting, let config = configuration,
                  config.targets.contains(where: { FlowPolicy.shouldProxy(identity, target: $0, host: endpoint.hostname, port: port, userID: config.userID) }),
                  !FlowPolicy.isLoopback(destination.host) else { return false }
            // An accepted target connection is never silently retried DIRECT.
            guard relays.count < 256 else {
                tcp.closeReadWithError(ProxyFailure.invalid("代理连接数达到上限。")); tcp.closeWriteWithError(ProxyFailure.invalid("代理连接数达到上限。")); return true
            }
            let id = UUID()
            acceptedFlows += 1
            if acceptedFlows == 1 { NSLog("CoFish transparent proxy accepted its first verified application TCP flow.") }
            let relay = TCPFlowRelay(flow: tcp, proxy: config.upstream, destination: destination, queue: queue) { [weak self] failed in
                self?.relays.removeValue(forKey: id); if failed { self?.failures += 1 }
            }
            relays[id] = relay; relay.start(); return true
        }
    }
    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)? = nil) {
        queue.async {
            guard messageData.count <= 1024,
                  let message = try? JSONSerialization.jsonObject(with: messageData) as? [String: String],
                  message["command"] == "status" else { completionHandler?(nil); return }
            completionHandler?(try? JSONSerialization.data(withJSONObject: ["activeTCP": self.relays.count, "acceptedTCP": self.acceptedFlows, "failedTCP": self.failures]))
        }
    }
    override func stopProxy(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        queue.async { self.shutdown(); completionHandler() }
    }
    private func shutdown() {
        accepting = false
        let current = Array(relays.values); current.forEach { $0.cancel() }; relays.removeAll(); configuration = nil
    }
}

private final class TCPFlowRelay {
    let flow: NEAppProxyTCPFlow
    let tunnel: ProxyTunnel
    let queue: DispatchQueue
    let finished: (Bool) -> Void
    var closed = false, readEOF = false, writeEOF = false
    init(flow: NEAppProxyTCPFlow, proxy: UpstreamProxy, destination: Destination, queue: DispatchQueue, finished: @escaping (Bool) -> Void) {
        self.flow = flow; self.queue = queue; self.finished = finished
        tunnel = ProxyTunnel(proxy: proxy, destination: destination, queue: queue)
    }
    func start() {
        tunnel.start { result in
            switch result {
            case .failure(let error): self.cancel(error)
            case .success(let extra):
                self.flow.open(withLocalEndpoint: nil) { error in self.queue.async {
                    guard !self.closed else { return }
                    if let error { self.cancel(error); return }
                    self.readApp()
                    if extra.isEmpty { self.readProxy() }
                    else { self.flow.write(extra) { error in self.queue.async { if let error { self.cancel(error) } else { self.readProxy() } } } }
                } }
            }
        }
    }
    func readApp() {
        guard !closed else { return }
        flow.readData { data, error in self.queue.async {
            guard !self.closed else { return }
            if let error { self.cancel(error); return }
            let data = data ?? Data()
            guard data.count <= 1024 * 1024 else { self.cancel(ProxyFailure.invalid("单次流缓冲超出限制。")); return }
            self.tunnel.send(data.isEmpty ? nil : data, final: data.isEmpty) { error in
                if let error { self.cancel(error) }
                else if data.isEmpty { self.readEOF = true; self.flow.closeReadWithError(nil); self.finishIfDone() }
                else { self.readApp() }
            }
        } }
    }
    func readProxy() {
        guard !closed else { return }
        tunnel.receive { data, eof, error in
            guard !self.closed else { return }
            if let error { self.cancel(error); return }
            let next = {
                if eof { self.writeEOF = true; self.flow.closeWriteWithError(nil); self.finishIfDone() }
                else { self.readProxy() }
            }
            if let data, !data.isEmpty { self.flow.write(data) { error in self.queue.async { if let error { self.cancel(error) } else { next() } } } }
            else { next() }
        }
    }
    func finishIfDone() { if readEOF && writeEOF { cancel() } }
    func cancel(_ error: Error? = nil) {
        guard !closed else { return }; closed = true
        tunnel.cancel(); flow.closeReadWithError(error); flow.closeWriteWithError(error); finished(error != nil)
    }
}
