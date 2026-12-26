// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PrepayBar",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "PrepayCore"),
        .executableTarget(name: "PrepayBar", dependencies: ["PrepayCore"]),
        .testTarget(name: "PrepayCoreTests", dependencies: ["PrepayCore"]),
    ]
)
