// swift-tools-version: 6.2
import PackageDescription

let warnings: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
    name: "Skynoob",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "Agent", swiftSettings: warnings),
        .executableTarget(name: "Skynoob", dependencies: ["Agent"], swiftSettings: warnings),
        .testTarget(name: "AgentTests", dependencies: ["Agent"], swiftSettings: warnings)
    ]
)
