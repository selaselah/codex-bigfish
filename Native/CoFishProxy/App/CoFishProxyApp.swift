import AppKit
import ProxyCore

@main
enum CoFishProxyApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = ProxyAppDelegate(); app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class ProxyAppDelegate: NSObject, NSApplicationDelegate {
    private var controller: ProxyController?
    private var server: ControlServer?
    private var idle: Timer?
    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let directory = try ControlServer.privateDirectory()
            let controller = ProxyController(directory: directory); self.controller = controller
            let server = ControlServer(directory: directory) { [weak controller] request, peer, completion in
                controller?.handle(request, peer: peer, completion: completion)
            }
            server.activity = { [weak self] in self?.idle?.invalidate() }
            server.afterResponse = { [weak self] in self?.scheduleExit() }
            try server.start(); self.server = server; scheduleExit()
        } catch {
            // No persistent GUI, no automatic system changes, no privileged
            // fallback. The CoFish caller reports a missing control endpoint.
            NSLog("CoFish Proxy could not start: %@", error.localizedDescription)
            NSApp.terminate(nil)
        }
    }
    private func scheduleExit() {
        idle?.invalidate()
        let timer = Timer(timeInterval: 15, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.server?.activeConnections == 0 && self.controller?.busy == false { NSApp.terminate(nil) }
                else { self.scheduleExit() }
            }
        }
        RunLoop.main.add(timer, forMode: .common); idle = timer
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        idle?.invalidate(); server?.stop(); controller?.terminate()
        return .terminateNow
    }
}
