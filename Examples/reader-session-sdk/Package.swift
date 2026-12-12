// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ReaderSessionExample",
    platforms: [.macOS("15.0")],
    products: [
        .library(name: "ReaderSessionExample", targets: ["ReaderSessionExample"]),
        .executable(name: "ReaderSessionProof", targets: ["ReaderSessionProof"])
    ],
    dependencies: [.package(name: "Baren", path: "../..")],
    targets: [
        .target(name: "ReaderSessionExample", dependencies: [.product(name: "BarenCore", package: "Baren")]),
        .executableTarget(name: "ReaderSessionProof", dependencies: ["ReaderSessionExample"]),
        .testTarget(name: "ReaderSessionExampleTests", dependencies: ["ReaderSessionExample"])
    ]
)
