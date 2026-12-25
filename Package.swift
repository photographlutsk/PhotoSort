// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PhotoSort",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "PhotoSort",
            path: "Sources/PhotoSort"
        )
    ]
)
