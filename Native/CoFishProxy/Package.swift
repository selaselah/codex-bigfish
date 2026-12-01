// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CoFishProxy",
    platforms: [.macOS(.v13)],
    products: [.library(name: "ProxyCore", targets: ["ProxyCore"])],
    targets: [
        .systemLibrary(name: "AuditIdentity", path: "AuditIdentity"),
        .target(name: "ProxyCore"),
        .target(name: "ProxySystem", dependencies: ["ProxyCore", "AuditIdentity"], path: "Shared"),
        .testTarget(name: "ProxyCoreTests", dependencies: ["ProxyCore"]),
        .testTarget(name: "ProxySystemTests", dependencies: ["ProxyCore", "ProxySystem"])
    ]
)
