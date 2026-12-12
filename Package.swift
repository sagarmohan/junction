// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Junction",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Junction",
            path: "Sources/Junction"
        ),
        // MCP server for Claude: adds G-code to Junction's queue. Bundled as junction-mcp.
        .executableTarget(
            name: "JunctionMCP",
            path: "Sources/JunctionMCP"
        ),
    ]
)
