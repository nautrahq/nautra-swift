// swift-tools-version: 6.2
// SPDX-License-Identifier: Apache-2.0
import PackageDescription

let package = Package(
    name: "nautra-swift",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "NautraKit", targets: ["NautraKit"])],
    targets: [
        .target(name: "NautraKit", resources: [.copy("Page")]),
        .testTarget(name: "NautraKitTests", dependencies: ["NautraKit"], resources: [.copy("Fixtures")]),
    ]
)
