// swift-tools-version: 6.0
//
// AstraCore enthält die komplette, engine-unabhängige Spiellogik
// (Bewegung, Spawner, Power-ups, Upgrades, Persistenz).
// Die iOS-App (Ordner `App/`) rendert diese Logik mit SceneKit + SwiftUI.
// Dadurch ist die Logik per `swift test` auf dem Mac testbar und ein späterer
// Wechsel des Renderers (z. B. RealityKit) betrifft nur die App-Schicht.

import PackageDescription

let package = Package(
    name: "AstraEscape",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "AstraCore", targets: ["AstraCore"]),
    ],
    targets: [
        .target(name: "AstraCore", path: "Sources/AstraCore"),
        .testTarget(
            name: "AstraCoreTests",
            dependencies: ["AstraCore"],
            path: "Tests/AstraCoreTests"
        ),
    ]
)
