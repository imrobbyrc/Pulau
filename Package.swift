// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Pulau",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "Pulau",
            resources: [.copy("Resources/ProviderIcons"), .copy("Resources/PiBridge")]
        ),
        .testTarget(name: "PulauTests", dependencies: ["Pulau"]),
    ]
)
