// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "RadioMenu",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "RadioMenu", path: "Sources/RadioMenu")
    ]
)
