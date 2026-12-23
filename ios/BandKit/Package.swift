// swift-tools-version:6.0
import PackageDescription

// BandKit is the iPhone app's Bluetooth protocol core, kept free of
// CoreBluetooth and UIKit so `swift test` runs it on a Mac.
let package = Package(
    name: "BandKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "BandKit", targets: ["BandKit"])],
    targets: [
        .target(name: "BandKit"),
        .testTarget(name: "BandKitTests", dependencies: ["BandKit"]),
    ]
)
