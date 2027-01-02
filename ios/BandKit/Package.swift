// swift-tools-version:6.0
import PackageDescription

// BandKit is the iPhone app's Bluetooth protocol core; BandSync is the phone's
// side of a sync (the frame store, uploads, the per-connection driver). Both
// stay free of CoreBluetooth and UIKit so `swift test` runs them on a Mac.
let package = Package(
    name: "BandKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "BandKit", targets: ["BandKit"]),
        .library(name: "BandSync", targets: ["BandSync"]),
    ],
    targets: [
        .target(name: "BandKit"),
        .target(name: "BandSync", dependencies: ["BandKit"]),
        .testTarget(name: "BandKitTests", dependencies: ["BandKit"]),
        .testTarget(name: "BandSyncTests", dependencies: ["BandSync", "BandKit"]),
    ]
)
