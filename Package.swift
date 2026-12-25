// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "WorkDeck",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "WorkDeck", targets: ["WorkDeck"])
    ],
    targets: [
        .executableTarget(
            name: "WorkDeck",
            path: "Sources/WorkDeck",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        )
    ]
)
