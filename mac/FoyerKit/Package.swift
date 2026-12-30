// swift-tools-version: 6.2
import PackageDescription

// Everything that isn't UI: the Plex API, channel lists, library matching.
// No dependencies, so `swift test` stays fast.
let package = Package(
    name: "FoyerKit",
    platforms: [.macOS(.v26)],
    products: [.library(name: "FoyerKit", targets: ["FoyerKit"])],
    targets: [
        .target(name: "LiveHTTP", linkerSettings: [.linkedLibrary("curl")]),
        .target(name: "FoyerKit", dependencies: ["LiveHTTP"], resources: [.copy("Resources/channels.json")]),
        .testTarget(name: "FoyerKitTests", dependencies: ["FoyerKit"]),
    ]
)
