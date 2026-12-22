// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "DisplayDeck",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "DisplayPrivate",
            path: "Sources/DisplayPrivate",
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreGraphics"), .linkedFramework("Foundation")]
        ),
        .executableTarget(
            name: "DisplayDeck",
            dependencies: ["DisplayPrivate"],
            path: "Sources/DisplayDeck",
            linkerSettings: [.linkedFramework("ServiceManagement")]
        ),
    ]
)
