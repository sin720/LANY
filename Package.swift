// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "keepsome",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "KeepSomeCore", targets: ["KeepSomeCore"]),
        .executable(name: "keepsome", targets: ["keepsome"]),
        .executable(name: "KeepSomeApp", targets: ["KeepSomeApp"]),
    ],
    targets: [
        .target(name: "KeepSomeCore", resources: [.copy("Resources/rules.json")]),
        .executableTarget(name: "keepsome", dependencies: ["KeepSomeCore"]),
        .executableTarget(name: "KeepSomeApp", dependencies: ["KeepSomeCore"]),
        .testTarget(name: "KeepSomeCoreTests", dependencies: ["KeepSomeCore"]),
    ]
)
