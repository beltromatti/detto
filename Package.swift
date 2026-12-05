// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Detto",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.5", traits: [])
    ],
    targets: [
        .executableTarget(name: "Detto", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")])
    ]
)
