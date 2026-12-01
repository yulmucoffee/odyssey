// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OdysseyKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "OdysseyCore", targets: ["OdysseyCore"]),
        .library(name: "OdysseyActivity", targets: ["OdysseyActivity"]),
    ],
    targets: [
        .target(name: "OdysseyCore"),
        .target(name: "OdysseyActivity"),
        .testTarget(name: "OdysseyCoreTests", dependencies: ["OdysseyCore"]),
    ]
)
