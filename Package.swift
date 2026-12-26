// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DSP56003",
    platforms: [.macOS(.v14)],
    products: [.library(name: "DSP56003", targets: ["DSP56003"])],
    targets: [
        .target(name: "DSP56003", path: "Sources/DSP56003"),
        .testTarget(name: "DSP56003Tests", dependencies: ["DSP56003"], path: "Tests/DSP56003Tests")
    ]
)
