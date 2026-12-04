// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LaunchDeck",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "LaunchDeck", targets: ["LaunchDeck"])],
    targets: [
        .target(name: "LaunchDeckCore"),
        .executableTarget(name: "LaunchDeck", dependencies: ["LaunchDeckCore"]),
        .testTarget(name: "LaunchDeckCoreTests", dependencies: ["LaunchDeckCore"]),
        .testTarget(name: "LaunchDeckLayoutTests", dependencies: ["LaunchDeck"]),
    ]
)
