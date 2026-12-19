// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Skynoob",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "Agent"),
        .executableTarget(name: "Skynoob", dependencies: ["Agent"]),
        .testTarget(name: "AgentTests", dependencies: ["Agent"])
    ]
)
