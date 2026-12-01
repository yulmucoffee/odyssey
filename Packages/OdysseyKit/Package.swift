// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OdysseyKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "OdysseyCore", targets: ["OdysseyCore"]),
        .library(name: "OdysseyActivity", targets: ["OdysseyActivity"]),
        .library(name: "OdysseyCelestial", targets: ["OdysseyCelestial"]),
        .library(name: "OdysseyEphemeris", targets: ["OdysseyEphemeris"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.0.0"), // MIT
    ],
    targets: [
        .target(name: "OdysseyCore"),
        .target(name: "OdysseyActivity"),
        .testTarget(name: "OdysseyCoreTests", dependencies: ["OdysseyCore"]),
        .target(name: "OdysseyEphemeris", dependencies: ["OdysseyCore"]),
        .testTarget(name: "OdysseyEphemerisTests", dependencies: ["OdysseyEphemeris", "OdysseyCore"]),
        .target(
            name: "OdysseyCelestial",
            dependencies: ["OdysseyCore", "OdysseyEphemeris", .product(name: "GRDB", package: "GRDB.swift")],
            resources: [.copy("Resources/celestial.sqlite"), .copy("Resources/ATTRIBUTION.md")]
        ),
        .testTarget(
            name: "OdysseyCelestialTests",
            dependencies: ["OdysseyCelestial", "OdysseyEphemeris", .product(name: "GRDB", package: "GRDB.swift")]
        ),
    ]
)
