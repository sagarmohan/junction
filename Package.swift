// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Junction",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Junction",
            path: "Sources/Junction",
            // Link AVKit itself. Without it the tour video's player class can't be found at
            // run time and Junction aborts when the video window opens (build 90 crash).
            linkerSettings: [.linkedFramework("AVKit")]
        ),
        // MCP server for Claude: adds G-code to Junction's queue. Bundled as junction-mcp.
        .executableTarget(
            name: "JunctionMCP",
            path: "Sources/JunctionMCP"
        ),
    ]
)
