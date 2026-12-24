// swift-tools-version:6.0
import PackageDescription

// DomestiqueCore is everything the native apps share that isn't a view: the
// /v1 models and client, the offline store and outbox, and the logic ported
// from the PWA. DomestiqueDesign holds DESIGN.md's tokens, type and shared
// components. Both build for iOS and macOS so `swift test` runs them on a Mac.
let package = Package(
    name: "DomestiqueKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "DomestiqueCore", targets: ["DomestiqueCore"]),
        .library(name: "DomestiqueDesign", targets: ["DomestiqueDesign"]),
    ],
    targets: [
        .target(name: "DomestiqueCore"),
        .target(
            name: "DomestiqueDesign",
            dependencies: ["DomestiqueCore"],
            resources: [.copy("Resources/Fonts")]
        ),
        .testTarget(
            name: "DomestiqueCoreTests",
            dependencies: ["DomestiqueCore"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(name: "DomestiqueDesignTests", dependencies: ["DomestiqueDesign"]),
    ]
)
