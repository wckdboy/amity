// swift-tools-version: 6.0
// Offscreen renderer for the app's body and world. Not part of the app target: XcodeGen builds
// only `App/Phren`. World.swift and Body.swift are symlinks to the app's own files.
import PackageDescription

let package = Package(
    name: "Snapshot",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "../../PhrenCore")],
    targets: [
        .executableTarget(
            name: "Snapshot",
            dependencies: ["PhrenCore"],
            swiftSettings: [.swiftLanguageMode(.v6)])
    ])
