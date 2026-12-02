// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "RadioWheel",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "RadioWheel", path: "Sources/RadioWheel")
    ]
)
