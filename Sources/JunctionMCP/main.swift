import Foundation
import Security

// junction-mcp: a tiny MCP server that lets Claude (Claude Desktop, Claude Code) or Muse Code add
// G-code files to Junction's print queue.
//
// It speaks MCP over stdio: newline-delimited JSON-RPC 2.0, one message per line.
// It only reads and writes files in Junction's queue folder. It never opens the serial
// port and cannot start, stop or change a print: the user presses Print in Junction.
//
// Hand-off with the app (see PrintQueue.swift; keep the two in step):
//   ~/Library/Application Support/Junction/Queue/queue.json   the queue (written only by the app)
//   ~/Library/Application Support/Junction/Queue/Inbox/       drop box (written by this server)
//     <id>.gcode + <id>.json   a file to add; the .json (name, note, source) is written last
//     <id>.remove              a queue item id to remove

/// Who started this server, shown as the queue item's source. Set from `initialize`.
var agentName = "Claude"

let serverName = "junction"
let serverVersion = "0.4.0"
let maxFileBytes = 500 * 1024 * 1024
let gcodeExtensions: Set<String> = ["gcode", "gco", "g"]

/// The App Group folder shared with Junction when this helper is signed with an App Group
/// entitlement (the App Store build, where Claude starts it in its own sandbox).
let sharedFolder: URL? = {
    guard let task = SecTaskCreateFromSelf(nil),
          let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil),
          let group = (value as? [String])?.first else { return nil }
    return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
}()
/// True when running in the App Sandbox (App Store build): files outside the shared folder
/// can't be read, so Claude must send G-code as text.
let isSandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil

let queueDir = sharedFolder?.appendingPathComponent("Queue", isDirectory: true)
    ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Junction/Queue", isDirectory: true)
let inboxDir = queueDir.appendingPathComponent("Inbox", isDirectory: true)
let queueFile = queueDir.appendingPathComponent("queue.json")

// MARK: - JSON-RPC plumbing

func write(_ object: [String: Any]) {
    guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return }
    data.append(0x0A)
    FileHandle.standardOutput.write(data)
}

func log(_ message: String) {
    // stderr is shown in the client's MCP log; stdout is reserved for protocol messages.
    FileHandle.standardError.write(Data("junction-mcp: \(message)\n".utf8))
}

func respond(_ id: Any, result: [String: Any]) {
    write(["jsonrpc": "2.0", "id": id, "result": result])
}

func respond(_ id: Any, errorCode: Int, message: String) {
    write(["jsonrpc": "2.0", "id": id, "error": ["code": errorCode, "message": message]])
}

struct ToolError: Error { let message: String }

func text(_ s: String, isError: Bool = false) -> [String: Any] {
    ["content": [["type": "text", "text": s]], "isError": isError]
}

// MARK: - Tools

let tools: [[String: Any]] = [
    [
        "name": "add_to_queue",
        "title": "Add G-code to Junction's print queue",
        "description": """
            Adds sliced G-code to the print queue in Junction, the Mac app that runs the \
            user's Creality Ender 3 V2 3D Printer (Marlin, 220 x 220 mm bed). \
            If you generated or wrote the G-code yourself, pass it as `gcode` (the full text) \
            and do NOT save it to a file first: Junction stores it in its own queue folder, \
            so no copies are left in the user's folders. Use `path` only for a .gcode file \
            that already exists on this Mac (for example one the user sliced); Junction \
            copies it and leaves the original alone. \
            The G-code must already be sliced for the Ender 3 V2 3D Printer. This only queues it: the \
            user reviews it in Junction's Print Queue (with a 3D preview) and starts the \
            print. Junction must be running to pick it up; if it isn't, the file waits \
            until it opens.
            """,
        "inputSchema": [
            "type": "object",
            "properties": [
                "gcode": ["type": "string", "description": "The full G-code text. Preferred for G-code you created: don't write it to disk first."],
                "path": ["type": "string", "description": "Only for an existing .gcode/.gco/.g file on this Mac, e.g. one the user sliced. Absolute path; ~ is allowed. Junction copies it."],
                "name": ["type": "string", "description": "Name to show in the queue, e.g. \"Cable clip x4\". Defaults to the file name."],
                "note": ["type": "string", "description": "Optional note shown with the item, e.g. what it is for or which filament to load."],
            ],
        ],
    ],
    [
        "name": "list_queue",
        "title": "List Junction's print queue",
        "description": "Lists the prints waiting in Junction's queue, in order, with each item's id, layers, slicer time estimate and filament. Also lists files sent but not yet picked up by Junction.",
        "inputSchema": ["type": "object", "properties": [String: Any]()],
        "annotations": ["readOnlyHint": true],
    ],
    [
        "name": "remove_from_queue",
        "title": "Remove an item from Junction's print queue",
        "description": "Removes one item from Junction's print queue by its id (from list_queue). It does not affect a print that is already running.",
        "inputSchema": [
            "type": "object",
            "properties": ["id": ["type": "string", "description": "The item's id from list_queue."]],
            "required": ["id"],
        ],
        "annotations": ["destructiveHint": true],
    ],
]

func ensureInbox() throws {
    try FileManager.default.createDirectory(at: inboxDir, withIntermediateDirectories: true)
}

/// A quick check that the text looks like G-code: some G0/G1 moves near the top.
func looksLikeGCode(_ data: Data) -> Bool {
    let head = String(decoding: data.prefix(2_000_000), as: UTF8.self)
    var moves = 0
    for line in head.split(separator: "\n", omittingEmptySubsequences: true) {
        let t = line.drop(while: { $0 == " " || $0 == "\t" })
        if t.hasPrefix("G1 ") || t.hasPrefix("G0 ") || t.hasPrefix("G1\t") || t.hasPrefix("G0\t") {
            moves += 1
            if moves >= 10 { return true }
        }
    }
    return false
}

func addToQueue(_ args: [String: Any]) throws -> String {
    let path = (args["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let gcode = args["gcode"] as? String
    let note = (args["note"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    guard (path?.isEmpty == false) != (gcode?.isEmpty == false) else {
        throw ToolError(message: "Give exactly one of `path` or `gcode`.")
    }
    try ensureInbox()
    let id = UUID().uuidString
    let dest = inboxDir.appendingPathComponent("\(id).gcode")
    var defaultName = "Untitled"
    var bytes = 0

    if let path, !path.isEmpty {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard gcodeExtensions.contains(url.pathExtension.lowercased()) else {
            throw ToolError(message: "\(url.lastPathComponent) isn't a .gcode, .gco or .g file.")
        }
        if isSandboxed && !FileManager.default.isReadableFile(atPath: url.path) {
            throw ToolError(message: "Junction can't read files from other folders. Send the G-code text as `gcode` instead.")
        }
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values?.isRegularFile == true, let size = values?.fileSize else {
            throw ToolError(message: "No file at \(url.path).")
        }
        guard size <= maxFileBytes else { throw ToolError(message: "The file is larger than 500 MB.") }
        let head = try FileHandle(forReadingFrom: url).readData(ofLength: 2_000_000)
        guard looksLikeGCode(head) else { throw ToolError(message: "\(url.lastPathComponent) doesn't look like G-code (no G0/G1 moves).") }
        try FileManager.default.copyItem(at: url, to: dest)
        defaultName = url.deletingPathExtension().lastPathComponent
        bytes = size
    } else if let gcode {
        let data = Data(gcode.utf8)
        guard data.count <= maxFileBytes else { throw ToolError(message: "The G-code is larger than 500 MB.") }
        guard looksLikeGCode(data) else { throw ToolError(message: "That text doesn't look like G-code (no G0/G1 moves).") }
        try data.write(to: dest, options: .atomic)
        bytes = data.count
    }

    let name = (args["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? defaultName
    var meta: [String: Any] = ["name": name, "source": agentName, "addedAt": ISO8601DateFormatter().string(from: Date())]
    if let note { meta["note"] = note }
    if let path, !path.isEmpty { meta["originalPath"] = (path as NSString).expandingTildeInPath }
    // The sidecar goes last: Junction only takes a .gcode once its .json exists.
    let metaData = try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted])
    try metaData.write(to: inboxDir.appendingPathComponent("\(id).json"), options: .atomic)

    let waiting = currentQueue().count
    return """
        Sent "\(name)" (\(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))) to Junction's print queue. \
        It will be number \(waiting + pendingInbox().count) in the queue once Junction picks it up (within a few seconds while Junction is open). \
        The user starts the print from Junction's Print Queue.
        """
}

struct QueueEntry {
    let id: String
    let name: String
    let source: String?
    let note: String?
    let layers: Int?
    let seconds: Double?
    let grams: Double?
    let bytes: Int?
}

func currentQueue() -> [QueueEntry] {
    guard let data = try? Data(contentsOf: queueFile),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let items = root["items"] as? [[String: Any]] else { return [] }
    return items.compactMap { d in
        guard let id = d["id"] as? String, let name = d["name"] as? String else { return nil }
        return QueueEntry(id: id, name: name, source: d["source"] as? String, note: d["note"] as? String,
                          layers: d["layers"] as? Int, seconds: d["estimatedSeconds"] as? Double,
                          grams: d["filamentG"] as? Double, bytes: d["bytes"] as? Int)
    }
}

/// Names of files sent to the inbox that Junction hasn't taken yet.
func pendingInbox() -> [String] {
    guard let files = try? FileManager.default.contentsOfDirectory(at: inboxDir, includingPropertiesForKeys: nil) else { return [] }
    return files.filter { $0.pathExtension == "json" }.compactMap { url in
        guard let data = try? Data(contentsOf: url),
              let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return d["name"] as? String
    }
}

func durationText(_ s: Double) -> String {
    let t = Int(s.rounded())
    return t >= 3600 ? "\(t / 3600)h \((t % 3600) / 60)m" : "\(t / 60)m"
}

func listQueue() -> String {
    let items = currentQueue()
    let pending = pendingInbox()
    if items.isEmpty && pending.isEmpty { return "Junction's print queue is empty." }
    var lines: [String] = []
    for (i, item) in items.enumerated() {
        var parts: [String] = []
        if let l = item.layers { parts.append("\(l) layers") }
        if let s = item.seconds { parts.append("about \(durationText(s))") }
        if let g = item.grams { parts.append(String(format: "%.1f g", g)) }
        if let src = item.source { parts.append("from \(src)") }
        var line = "\(i + 1). \(item.name)"
        if !parts.isEmpty { line += " (\(parts.joined(separator: ", ")))" }
        line += " [id: \(item.id)]"
        if let note = item.note { line += "\n   Note: \(note)" }
        lines.append(line)
    }
    if !pending.isEmpty {
        lines.append("Sent but not yet picked up (is Junction open?): " + pending.joined(separator: ", "))
    }
    return lines.joined(separator: "\n")
}

func removeFromQueue(_ args: [String: Any]) throws -> String {
    guard let id = (args["id"] as? String)?.trimmingCharacters(in: .whitespaces), UUID(uuidString: id) != nil else {
        throw ToolError(message: "Give the item's id from list_queue.")
    }
    guard let item = currentQueue().first(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) else {
        throw ToolError(message: "No item with id \(id) in the queue.")
    }
    try ensureInbox()
    try Data(item.id.utf8).write(to: inboxDir.appendingPathComponent("\(UUID().uuidString).remove"), options: .atomic)
    return "Asked Junction to remove \"\(item.name)\" from the queue."
}

// MARK: - Main loop


func handle(_ message: [String: Any]) {
    let method = message["method"] as? String ?? ""
    guard let id = message["id"] else { return } // notifications need no reply
    let params = message["params"] as? [String: Any] ?? [:]

    switch method {
    case "initialize":
        let requested = params["protocolVersion"] as? String ?? "2025-06-18"
        let client = ((params["clientInfo"] as? [String: Any])?["name"] as? String ?? "").lowercased()
        agentName = client.contains("muse") ? "Muse" : "Claude"
        respond(id, result: [
            "protocolVersion": requested,
            "capabilities": ["tools": ["listChanged": false]],
            "serverInfo": ["name": serverName, "title": "Junction", "version": serverVersion],
            "instructions": "Use add_to_queue to send sliced G-code for the user's Ender 3 V2 3D Printer to Junction's print queue. Send G-code you made as the `gcode` text rather than saving a file first. Junction never starts a print on its own; the user presses Print.",
        ])
    case "ping":
        respond(id, result: [:])
    case "tools/list":
        respond(id, result: ["tools": tools])
    case "tools/call":
        let name = params["name"] as? String ?? ""
        let args = params["arguments"] as? [String: Any] ?? [:]
        do {
            switch name {
            case "add_to_queue": respond(id, result: text(try addToQueue(args)))
            case "list_queue": respond(id, result: text(listQueue()))
            case "remove_from_queue": respond(id, result: text(try removeFromQueue(args)))
            default: respond(id, errorCode: -32602, message: "Unknown tool: \(name)")
            }
        } catch let e as ToolError {
            respond(id, result: text(e.message, isError: true))
        } catch {
            respond(id, result: text(error.localizedDescription, isError: true))
        }
    default:
        respond(id, errorCode: -32601, message: "Method not found: \(method)")
    }
}

log("ready (queue folder: \(queueDir.path))")
while let line = readLine(strippingNewline: true) {
    guard !line.isEmpty else { continue }
    guard let data = line.data(using: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data) else {
        write(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
        continue
    }
    if let batch = object as? [[String: Any]] {
        batch.forEach(handle)
    } else if let message = object as? [String: Any] {
        handle(message)
    }
}
