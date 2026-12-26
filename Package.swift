// swift-tools-version: 6.0
import PackageDescription

let settings: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "MANIAIC",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "MANIAIC", targets: ["MANIAIC"]),
        .executable(name: "maniaic-check", targets: ["maniaic-check"]),
        .executable(name: "maniaic-mcp", targets: ["maniaic-mcp"]),
        .library(name: "ManiaicCore", targets: ["ManiaicCore"]),
    ],
    targets: [
        .target(name: "ManiaicCore", swiftSettings: settings),
        .executableTarget(name: "MANIAIC", dependencies: ["ManiaicCore"], swiftSettings: settings),
        .executableTarget(name: "maniaic-check", dependencies: ["ManiaicCore"], swiftSettings: settings),
        .executableTarget(name: "maniaic-mcp", dependencies: ["ManiaicCore"], swiftSettings: settings),
        .testTarget(name: "ManiaicCoreTests", dependencies: ["ManiaicCore"], swiftSettings: settings),
    ]
)
