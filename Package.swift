// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Junction",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Junction",
            path: "Sources/Junction"
        )
    ]
)
