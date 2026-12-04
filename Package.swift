// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "RadioMenu",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Updates the app in place from GitHub releases.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1"),
    ],
    targets: [
        .executableTarget(
            name: "RadioMenu",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/RadioMenu",
            // The app bundle keeps Sparkle.framework in Contents/Frameworks.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        )
    ]
)
