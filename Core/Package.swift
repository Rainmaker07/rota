// swift-tools-version:5.9
import PackageDescription

// The app compiles these sources directly; this package exists so the planning
// logic and the Excel writer can be tested without a simulator.
let package = Package(
    name: "RotaCore",
    targets: [
        .target(name: "RotaCore"),
        .testTarget(name: "RotaCoreTests", dependencies: ["RotaCore"]),
    ]
)
