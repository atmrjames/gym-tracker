// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GymCore",
    platforms: [.iOS("27.0"), .watchOS("27.0"), .macOS("26.0")],
    products: [
        .library(name: "GymCore", targets: ["GymCore"]),
        .library(name: "GymStore", targets: ["GymStore"]),
    ],
    targets: [
        .target(name: "GymCore"),
        // SwiftData store; compiles to nothing where SwiftData isn't available (Linux CI).
        .target(name: "GymStore", dependencies: ["GymCore"]),
        .testTarget(name: "GymCoreTests", dependencies: ["GymCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "GymStoreTests", dependencies: ["GymStore", "GymCore"], resources: [.copy("Fixtures")]),
    ]
)
