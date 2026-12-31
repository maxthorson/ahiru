// swift-tools-version: 6.0
// AhiruCore: everything that isn't UI. Storage, transcripts, the local model client,
// review generation, and the tutor's rules. Kept separate so it can be tested with
// `swift test` and shared with an iPad app later.
import PackageDescription

let package = Package(
    name: "AhiruCore",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "AhiruCore", targets: ["AhiruCore"]),
        // Live-model smoke tests: `swift run ahiru-smoke --help`
        .executable(name: "ahiru-smoke", targets: ["ahiru-smoke"]),
    ],
    targets: [
        .target(name: "AhiruCore", resources: [.copy("Resources/series-circuits.vtt")]),
        .executableTarget(name: "ahiru-smoke", dependencies: ["AhiruCore"],
                          resources: [.copy("Resources/radioactive-decay.vtt")]),
        .testTarget(name: "AhiruCoreTests", dependencies: ["AhiruCore"]),
    ],
    swiftLanguageModes: [.v5]
)
