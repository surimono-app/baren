// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ReaderCheck",
    dependencies: [.package(name: "Baren", path: "../..")],
    targets: [
        .executableTarget(name: "ReaderCheck", dependencies: [.product(name: "BarenCore", package: "Baren")])
    ]
)
