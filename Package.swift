// swift-tools-version:5.9
import PackageDescription
import Foundation

// junction-mcp carries its own Info.plist inside the binary (a command-line tool has no
// bundle), so macOS can identify it. The App Store build needs this for its sandbox.
let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path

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
            path: "Sources/JunctionMCP",
            exclude: ["Info.plist"],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                              "-Xlinker", "\(packageRoot)/Sources/JunctionMCP/Info.plist"])
            ]
        ),
    ]
)
