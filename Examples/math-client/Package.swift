// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MathClient",
    platforms: [.macOS("15.0")],
    dependencies: [.package(name: "Baren", path: "../..")],
    targets: [
        .executableTarget(name: "MathClient", dependencies: [.product(name: "BarenCore", package: "Baren")])
    ]
)
