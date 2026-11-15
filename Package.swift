// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "IoniqBar",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "IoniqCore", targets: ["IoniqCore"]),
        .executable(name: "IoniqBar", targets: ["IoniqBar"]),
        .executable(name: "ioniq-cli", targets: ["IoniqCLI"]),
    ],
    targets: [
        .target(name: "IoniqCore"),
        .executableTarget(name: "IoniqBar", dependencies: ["IoniqCore"]),
        .executableTarget(name: "IoniqCLI", dependencies: ["IoniqCore"]),
        .testTarget(
            name: "IoniqCoreTests",
            dependencies: ["IoniqCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
