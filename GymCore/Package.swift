// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GymCore",
    platforms: [.iOS("27.0"), .watchOS("27.0"), .macOS("26.0")],
    products: [.library(name: "GymCore", targets: ["GymCore"])],
    targets: [
        .target(name: "GymCore"),
        .testTarget(name: "GymCoreTests", dependencies: ["GymCore"], resources: [.copy("Fixtures")]),
    ]
)
