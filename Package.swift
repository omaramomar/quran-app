// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "QuranCore",
    platforms: [.macOS(.v13), .iOS(.v17)],
    products: [
        .library(name: "QuranCore", targets: ["QuranCore"]),
    ],
    targets: [
        .target(name: "QuranCore"),
        .testTarget(name: "QuranCoreTests", dependencies: ["QuranCore"]),
    ]
)
