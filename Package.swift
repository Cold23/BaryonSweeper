// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BaryonSweeper",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "BaryonSweeper", targets: ["BaryonSweeper"]),
    ],
    targets: [
        .target(name: "SweeperCore"),
        .executableTarget(name: "BaryonSweeper", dependencies: ["SweeperCore"]),
        .testTarget(name: "SweeperCoreTests", dependencies: ["SweeperCore"]),
    ],
    swiftLanguageModes: [.v5]
)
