// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OdysseyKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "OdysseyFeatures", targets: ["OdysseyFeatures"]),
        .library(name: "OdysseyCore", targets: ["OdysseyCore"]),
    ],
    targets: [
        .target(name: "OdysseyCore"),
        .target(name: "OdysseyRender", dependencies: ["OdysseyCore"],
                resources: [.process("Shaders"), .copy("Assets")]),
        .target(name: "OdysseyDesign"),
        .target(name: "OdysseyFeatures", dependencies: ["OdysseyCore", "OdysseyRender", "OdysseyDesign"]),
        .testTarget(name: "OdysseyCoreTests", dependencies: ["OdysseyCore"]),
    ]
)
