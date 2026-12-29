// swift-tools-version: 6.2
import PackageDescription

// Pins the Swift OpenAPI Generator that scripts/generate-api runs. Nothing here ships.
let package = Package(
    name: "generator",
    platforms: [.macOS(.v26)],
    dependencies: [
        // The newest release whose output runs on the swift-openapi-runtime that PurserKit pins
        // (1.9.0). Later releases need runtime 1.11 or newer: raise the two together.
        .package(url: "https://github.com/apple/swift-openapi-generator", exact: "1.10.4")
    ],
    targets: [
        // A package needs a target of its own before SwiftPM resolves its dependencies.
        .target(name: "Pin")
    ]
)
