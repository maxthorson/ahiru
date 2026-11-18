// swift-tools-version: 6.0
// AhiruCore: everything that isn't UI. Storage, transcripts, the local model client,
// review generation, and the tutor's rules. Kept separate so it can be tested with
// `swift test` and shared with an iPad app later.
import PackageDescription

let package = Package(
    name: "AhiruCore",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [.library(name: "AhiruCore", targets: ["AhiruCore"])],
    targets: [
        .target(name: "AhiruCore", resources: [.copy("Resources/series-circuits.vtt")]),
        .testTarget(name: "AhiruCoreTests", dependencies: ["AhiruCore"]),
    ],
    swiftLanguageModes: [.v5]
)
