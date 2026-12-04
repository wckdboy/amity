// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PhrenCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "PhrenCore", targets: ["PhrenCore"]),
    ],
    targets: [
        .target(name: "PhrenCore"),
        .testTarget(name: "PhrenCoreTests", dependencies: ["PhrenCore"]),
    ]
)
