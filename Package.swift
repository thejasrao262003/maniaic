// swift-tools-version: 6.0
import PackageDescription

let settings: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "Director",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "Director", targets: ["Director"]),
        .executable(name: "director-check", targets: ["director-check"]),
        .executable(name: "director-mcp", targets: ["director-mcp"]),
        .library(name: "DirectorCore", targets: ["DirectorCore"]),
    ],
    targets: [
        .target(name: "DirectorCore", swiftSettings: settings),
        .executableTarget(name: "Director", dependencies: ["DirectorCore"], swiftSettings: settings),
        .executableTarget(name: "director-check", dependencies: ["DirectorCore"], swiftSettings: settings),
        .executableTarget(name: "director-mcp", dependencies: ["DirectorCore"], swiftSettings: settings),
        .testTarget(name: "DirectorCoreTests", dependencies: ["DirectorCore"], swiftSettings: settings),
    ]
)
