// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BibliographyClient",
    platforms: [.macOS("15.0")],
    dependencies: [.package(name: "Baren", path: "../..")],
    targets: [
        .executableTarget(name: "BibliographyClient", dependencies: [.product(name: "BarenCore", package: "Baren")])
    ]
)
