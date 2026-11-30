// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Jump",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "JumpCore", targets: ["JumpCore"]),
        .executable(name: "jump", targets: ["jump"]),
        .executable(name: "JumpApp", targets: ["JumpApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
    ],
    targets: [
        .target(name: "JumpCore"),
        .executableTarget(
            name: "jump",
            dependencies: ["JumpCore", .product(name: "ArgumentParser", package: "swift-argument-parser")]
        ),
        .executableTarget(name: "JumpApp", dependencies: ["JumpCore"]),
        .testTarget(
            name: "JumpCoreTests",
            dependencies: ["JumpCore"],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v5]
)
