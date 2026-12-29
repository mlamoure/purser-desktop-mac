// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PurserKit",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        .library(name: "PurserKit", targets: ["PurserKit"]),
        // The generated types, for the few places where an app names one itself.
        .library(name: "PurserAPI", targets: ["PurserAPI"]),
    ],
    dependencies: [
        // Both exact, so every checkout builds the same code. The runtime alone would let
        // swift-http-types float.
        .package(url: "https://github.com/apple/swift-openapi-runtime", exact: "1.9.0"),
        .package(url: "https://github.com/apple/swift-http-types", exact: "1.9.0"),
    ],
    targets: [
        // Generated code only, so it is not held to warnings as errors.
        .target(
            name: "PurserAPI",
            dependencies: [
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
            ]
        ),
        .target(
            name: "PurserKit",
            dependencies: [
                "PurserAPI",
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
            ],
            resources: [.copy("Synthetic/Fixtures")],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(
            name: "PurserKitTests",
            dependencies: ["PurserKit"],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
    ],
    swiftLanguageModes: [.v6]
)
