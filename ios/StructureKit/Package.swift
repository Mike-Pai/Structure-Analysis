// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "StructureKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "StructureKit", targets: ["StructureKit"])
    ],
    targets: [
        .target(name: "StructureKit"),
        .testTarget(name: "StructureKitTests", dependencies: ["StructureKit"]),
    ],
    swiftLanguageModes: [.v6]
)
