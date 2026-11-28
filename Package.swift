// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Spindle",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Spindle", targets: ["Spindle"]),
    ],
    targets: [
        // Pure logic: parsing, source arbitration, spin physics, tonearm geometry.
        // No AppKit, so it is fast to test.
        .target(name: "SpindleCore"),
        // The menu bar app and the desktop widget.
        .executableTarget(
            name: "Spindle",
            dependencies: ["SpindleCore"]
        ),
        .testTarget(
            name: "SpindleCoreTests",
            dependencies: ["SpindleCore"]
        ),
    ]
)
