import SwiftUI
import AppKit
import Observation

/// Connects Claude Desktop, Claude Code and Muse Code (Meta's terminal agent) to Junction's
/// MCP server (`junction-mcp`), so they can add G-code to the print queue. Nothing here
/// touches the printer.
@MainActor
@Observable
final class ClaudeSetup {
    static let shared = ClaudeSetup()

    enum Status: Equatable {
        case checking, missing, notConnected, connected, working, skipped, failed(String)
    }

    /// The MCP server inside Junction.app (or next to the binary when run with `swift run`).
    static var serverPath: String {
        let dir = Bundle.main.executableURL?.deletingLastPathComponent() ?? Bundle.main.bundleURL
        return dir.appendingPathComponent("junction-mcp").path
    }

    static let desktopBundleID = "com.anthropic.claudefordesktop"
    static var desktopConfig: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
    }
    static var codeCommand: String { "claude mcp add --scope user junction \"\(serverPath)\"" }
    static let examplePrompt = "Add ~/Downloads/cube.gcode to my Junction print queue."

    private(set) var server: Status = .checking
    private(set) var desktop: Status = .checking
    private(set) var code: Status = .checking
    private(set) var desktopNeedsRestart = false
    private(set) var claudeCLI: String?
    private(set) var muse: Status = .checking
    private(set) var museCLI: String?

    var isConnected: Bool { desktop == .connected || code == .connected || muse == .connected }

    // MARK: - Checking

    func refresh() {
        if Distribution.isAppStore {
            // The sandbox can't read or edit Claude's settings, so the user pastes them in
            // and tells Junction when it's done.
            let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.desktopBundleID) != nil
            desktop = !installed ? .missing : (UserDefaults.standard.bool(forKey: Self.desktopDoneKey) ? .connected : .notConnected)
            claudeCLI = nil
            code = UserDefaults.standard.bool(forKey: Self.codeDoneKey) ? .connected : .notConnected
            museCLI = nil
            muse = UserDefaults.standard.bool(forKey: Self.museDoneKey) ? .connected : .notConnected
        } else {
            desktop = desktopStatus()
            claudeCLI = Self.findClaudeCLI()
            code = codeStatus()
            museCLI = Self.findMuseCLI()
            muse = museStatus()
        }
        Task { await testServer() }
    }

    // MARK: - App Store build: settings the user pastes into Claude

    static let desktopDoneKey = "claude.desktopAddedByHand"
    static let codeDoneKey = "claude.codeAddedByHand"

    /// What goes in Claude Desktop's config file (Settings › Developer › Edit Config).
    static var desktopSnippet: String {
        """
        {
          "mcpServers": {
            "junction": {
              "command": "\(serverPath)"
            }
          }
        }
        """
    }

    func markAdded(desktop isDesktop: Bool, _ added: Bool) {
        UserDefaults.standard.set(added, forKey: isDesktop ? Self.desktopDoneKey : Self.codeDoneKey)
        refresh()
    }

    func markMuseAdded(_ added: Bool) {
        UserDefaults.standard.set(added, forKey: Self.museDoneKey)
        refresh()
    }

    func openDesktop() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.desktopBundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private func desktopStatus() -> Status {
        let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.desktopBundleID) != nil
            || FileManager.default.fileExists(atPath: "/Applications/Claude.app")
        guard installed else { return .missing }
        let servers = (Self.readJSON(Self.desktopConfig)?["mcpServers"] as? [String: Any]) ?? [:]
        let entry = servers["junction"] as? [String: Any]
        return entry?["command"] as? String == Self.serverPath ? .connected : .notConnected
    }

    private func codeStatus() -> Status {
        guard claudeCLI != nil else { return .missing }
        // User-scope servers live under "mcpServers" in ~/.claude.json.
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json")
        let servers = (Self.readJSON(file)?["mcpServers"] as? [String: Any]) ?? [:]
        return servers["junction"] != nil ? .connected : .notConnected
    }

    static func findClaudeCLI() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude",
                          "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(home)/.npm-global/bin/claude"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Starts junction-mcp and checks that it lists its tools.
    func testServer() async {
        server = .checking
        let path = Self.serverPath
        guard FileManager.default.isExecutableFile(atPath: path) else {
            server = .failed("junction-mcp is missing from the app. Rebuild with make-app.sh.")
            return
        }
        let input = """
            {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"junction-setup","version":"1"}}}
            {"jsonrpc":"2.0","id":2,"method":"tools/list"}

            """
        let result = await Self.run(path, [], input: input)
        server = result.output.contains("add_to_queue") ? .working : .failed("junction-mcp didn't answer as expected.")
    }

    // MARK: - Muse Code

    // Muse Code is Meta's terminal agent. It reads MCP servers from the "mcp_servers"
    // block of ~/.config/muse/settings.json, which must carry "schema_version": 1.
    // (The Muse app doesn't load MCP servers; it saves into a watch folder (WatchFolders.swift).)

    static let museDoneKey = "muse.addedByHand"
    static var museConfig: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/muse/settings.json")
    }

    /// The "junction" entry Junction puts in Muse Code's settings.
    static var museEntry: [String: Any] { ["transport": "stdio", "command": serverPath, "args": [String]()] }

    /// What the user adds to ~/.config/muse/settings.json by hand (App Store build).
    static var museSnippet: String {
        """
        {
          "schema_version": 1,
          "mcp_servers": {
            "junction": {
              "transport": "stdio",
              "command": "\(serverPath)",
              "args": []
            }
          }
        }
        """
    }

    static func findMuseCLI() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = ["\(home)/.local/bin/muse", "\(home)/.muse/bin/muse", "/opt/homebrew/bin/muse",
                          "/usr/local/bin/muse", "\(home)/.npm-global/bin/muse"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private func museStatus() -> Status {
        let hasSettings = FileManager.default.fileExists(atPath: Self.museConfig.deletingLastPathComponent().path)
        guard museCLI != nil || hasSettings else { return .missing }
        let servers = (Self.readJSON(Self.museConfig)?["mcp_servers"] as? [String: Any]) ?? [:]
        let entry = servers["junction"] as? [String: Any]
        return entry?["command"] as? String == Self.serverPath ? .connected : .notConnected
    }

    /// Adds Junction to Muse Code's settings, keeping everything else and a backup.
    func connectMuse() {
        let url = Self.museConfig
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var root: [String: Any] = [:]
            if FileManager.default.fileExists(atPath: url.path) {
                guard let existing = Self.readJSON(url) else {
                    muse = .failed("Muse Code's settings file isn't valid JSON, so Junction left it alone.")
                    return
                }
                root = existing
                let backup = url.appendingPathExtension("junction-backup")
                try? FileManager.default.removeItem(at: backup)
                try FileManager.default.copyItem(at: url, to: backup)
            }
            // Muse Code refuses to start without a schema version.
            if root["schema_version"] == nil { root["schema_version"] = 1 }
            var servers = root["mcp_servers"] as? [String: Any] ?? [:]
            servers["junction"] = Self.museEntry
            root["mcp_servers"] = servers
            let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: url, options: .atomic)
            muse = .connected
        } catch {
            muse = .failed(error.localizedDescription)
        }
    }

    // MARK: - Connecting

    /// Adds Junction to Claude Desktop's config, keeping everything else and a backup.
    func connectDesktop() {
        let url = Self.desktopConfig
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var root: [String: Any] = [:]
            if FileManager.default.fileExists(atPath: url.path) {
                guard let existing = Self.readJSON(url) else {
                    desktop = .failed("Claude's config file isn't valid JSON, so Junction left it alone.")
                    return
                }
                root = existing
                let backup = url.appendingPathExtension("junction-backup")
                try? FileManager.default.removeItem(at: backup)
                try FileManager.default.copyItem(at: url, to: backup)
            }
            var servers = root["mcpServers"] as? [String: Any] ?? [:]
            servers["junction"] = ["command": Self.serverPath]
            root["mcpServers"] = servers
            let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: url, options: .atomic)
            desktop = .connected
            desktopNeedsRestart = !NSRunningApplication.runningApplications(withBundleIdentifier: Self.desktopBundleID).isEmpty
        } catch {
            desktop = .failed(error.localizedDescription)
        }
    }

    /// Quits and reopens Claude Desktop so it loads the new server.
    func restartDesktop() async {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: Self.desktopBundleID) {
            app.terminate()
        }
        for _ in 0..<20 where !NSRunningApplication.runningApplications(withBundleIdentifier: Self.desktopBundleID).isEmpty {
            try? await Task.sleep(for: .milliseconds(250))
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.desktopBundleID) {
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
        desktopNeedsRestart = false
    }

    /// Runs `claude mcp add --scope user junction <path>`.
    func connectCode() async {
        guard let cli = claudeCLI else { code = .missing; return }
        code = .checking
        // Replace an older entry (e.g. one pointing at a build folder) so the path is current.
        _ = await Self.run(cli, ["mcp", "remove", "--scope", "user", "junction"])
        let result = await Self.run(cli, ["mcp", "add", "--scope", "user", "junction", Self.serverPath])
        if result.status == 0 || result.output.contains("already exists") {
            code = .connected
        } else {
            let text = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            code = .failed(text.isEmpty ? "The claude command failed." : String(text.suffix(200)))
        }
    }

    // MARK: - Helpers

    static func readJSON(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// Runs a command off the main thread and returns its exit status and combined output.
    static func run(_ path: String, _ args: [String], input: String? = nil) async -> (status: Int32, output: String) {
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = args
            var env = ProcessInfo.processInfo.environment
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            // Apps don't get the shell's PATH; npm installs of claude need node on it.
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
            process.environment = env
            let out = Pipe()
            process.standardOutput = out
            process.standardError = out
            let inPipe = Pipe()
            process.standardInput = inPipe
            do {
                try process.run()
            } catch {
                return (-1, error.localizedDescription)
            }
            if let input { inPipe.fileHandleForWriting.write(Data(input.utf8)) }
            try? inPipe.fileHandleForWriting.close()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }.value
    }
}

/// The guided setup window: three short steps.
struct ClaudeSetupView: View {
    @State private var setup = ClaudeSetup.shared
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles").font(.largeTitle).foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connect Junction to Claude").font(.title2.weight(.semibold))
                    Text("Claude can then add G-code to your print queue. Only you can start a print. Muse Code works too.")
                        .foregroundStyle(.secondary)
                }
            }

            step(1, "Junction's Claude tools", status: setup.server, detail: serverDetail) { EmptyView() }

            step(2, "Claude Desktop", status: setup.desktop, detail: desktopDetail) {
                if Distribution.isAppStore {
                    if setup.desktop == .notConnected {
                        VStack(alignment: .trailing, spacing: 6) {
                            Button("Copy settings") { copy(ClaudeSetup.desktopSnippet) }
                                .buttonStyle(ControlButtonStyle(kind: .primary))
                            Button("Open Claude") { setup.openDesktop() }
                            Button("I've added it") { setup.markAdded(desktop: true, true) }
                        }
                    } else if setup.desktop == .connected {
                        Button("Undo") { setup.markAdded(desktop: true, false) }
                    }
                } else if setup.desktop == .notConnected || isFailed(setup.desktop) {
                    Button("Connect") { setup.connectDesktop() }
                        .buttonStyle(ControlButtonStyle(kind: .primary))
                } else if setup.desktop == .connected && setup.desktopNeedsRestart {
                    Button("Restart Claude") { run { await setup.restartDesktop() } }
                        .buttonStyle(ControlButtonStyle(kind: .primary))
                }
            }

            step(3, "Claude Code (optional)", status: setup.code == .missing ? .skipped : setup.code, detail: codeDetail) {
                if Distribution.isAppStore {
                    if setup.code == .notConnected {
                        VStack(alignment: .trailing, spacing: 6) {
                            Button("Copy command") { copy(ClaudeSetup.codeCommand) }
                            Button("I've added it") { setup.markAdded(desktop: false, true) }
                        }
                    } else if setup.code == .connected {
                        Button("Undo") { setup.markAdded(desktop: false, false) }
                    }
                } else if setup.code == .notConnected || isFailed(setup.code) {
                    Button("Connect") { run { await setup.connectCode() } }
                }
            }

            step(4, "Muse Code (optional)", status: setup.muse == .missing ? .skipped : setup.muse, detail: museDetail) {
                if Distribution.isAppStore {
                    if setup.muse == .notConnected {
                        VStack(alignment: .trailing, spacing: 6) {
                            Button("Copy settings") { copy(ClaudeSetup.museSnippet) }
                            Button("I've added it") { setup.markMuseAdded(true) }
                        }
                    } else if setup.muse == .connected {
                        Button("Undo") { setup.markMuseAdded(false) }
                    }
                } else if setup.muse == .notConnected || isFailed(setup.muse) {
                    Button("Connect") { setup.connectMuse() }
                }
            }

            if setup.isConnected {
                GroupBox {
                    HStack {
                        Text("Try asking \(setup.desktop == .connected || setup.code == .connected ? "Claude" : "Muse"): “\(ClaudeSetup.examplePrompt)”")
                            .textSelection(.enabled)
                        Spacer()
                        Button("Copy") { copy(ClaudeSetup.examplePrompt) }
                    }
                    .padding(4)
                } label: { Label("You're connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            }

            Spacer(minLength: 0)
            HStack {
                Button("Check again") { setup.refresh() }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
            }
        }
        .padding(24)
        .frame(width: 560, height: Distribution.isAppStore ? 660 : 540)
        .onAppear { setup.refresh() }
    }

    // MARK: - Pieces

    @ViewBuilder
    private func step<Actions: View>(_ n: Int, _ title: String, status: ClaudeSetup.Status, detail: String,
                                     @ViewBuilder actions: () -> Actions) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(color(status).opacity(0.18)).frame(width: 28, height: 28)
                if status == .skipped {
                    Image(systemName: "minus").font(.callout.weight(.bold)).foregroundStyle(color(status))
                } else if status == .connected || status == .working {
                    Image(systemName: "checkmark").font(.callout.weight(.bold)).foregroundStyle(color(status))
                } else {
                    Text("\(n)").font(.callout.weight(.semibold)).foregroundStyle(color(status))
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer()
            actions().disabled(busy)
        }
    }

    private var serverDetail: String {
        switch setup.server {
        case .checking: return "Checking…"
        case .working: return "Working. Claude will find it inside Junction.app."
        case .failed(let s): return s
        default: return ""
        }
    }

    private var desktopDetail: String {
        switch setup.desktop {
        case .checking: return "Checking…"
        case .missing: return "Not installed. Get it from claude.ai/download, then press Check again."
        case .notConnected:
            return Distribution.isAppStore
                ? "Press Copy settings, then in Claude choose Settings › Developer › Edit Config. Paste into that file and save. If it already has \"mcpServers\", add just the \"junction\" entry inside it. Quit and reopen Claude, then press I've added it."
                : "Adds Junction to Claude's config (a backup is kept)."
        case .connected:
            if Distribution.isAppStore { return "Added. Look for “junction” under Claude's connectors." }
            return setup.desktopNeedsRestart ? "Added. Restart Claude to load it." : "Connected. Look for “junction” under Claude's connectors."
        case .failed(let s): return s
        case .working, .skipped: return ""
        }
    }

    private var codeDetail: String {
        switch setup.code {
        case .checking: return "Checking…"
        case .missing: return "Not on this Mac, so there's nothing to do here. This step is only for Claude Code, the version of Claude that runs in Terminal."
        case .notConnected:
            return Distribution.isAppStore
                ? "Only if you use Claude Code, the version of Claude that runs in Terminal. Press Copy command, paste it into Terminal and press Return, then press I've added it."
                : "Only if you use Claude Code, the version of Claude that runs in Terminal. Skip it if you just use the Claude app."
        case .connected: return "Connected. New Claude Code sessions can use Junction."
        case .failed(let s): return s
        case .working, .skipped: return ""
        }
    }

    private var museDetail: String {
        switch setup.muse {
        case .checking: return "Checking…"
        case .missing:
            return "Not on this Mac. This step is only for Muse Code, Meta's agent that runs in Terminal. For the Muse app, use a watch folder (Settings › Watch Folders)."
        case .notConnected:
            return Distribution.isAppStore
                ? "Only if you use Muse Code, Meta's agent that runs in Terminal. Press Copy settings and add it to ~/.config/muse/settings.json. If the file already has \"mcp_servers\", add just the \"junction\" entry inside it. Then press I've added it."
                : "Only if you use Muse Code, Meta's agent that runs in Terminal. Adds Junction to its settings (a backup is kept)."
        case .connected: return "Connected. New Muse Code sessions can use Junction. Type /mcp in Muse to check."
        case .failed(let s): return s
        case .working, .skipped: return ""
        }
    }

    private func color(_ s: ClaudeSetup.Status) -> Color {
        switch s {
        case .connected, .working: return .green
        case .failed: return .red
        case .missing, .skipped: return .secondary
        default: return .accentColor
        }
    }

    private func isFailed(_ s: ClaudeSetup.Status) -> Bool {
        if case .failed = s { return true }
        return false
    }

    private func run(_ work: @escaping @MainActor () async -> Void) {
        busy = true
        Task {
            await work()
            busy = false
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// One line for Settings or the Queue window: whether Claude is connected.
struct ClaudeConnectionStatus: View {
    @State private var setup = ClaudeSetup.shared

    var body: some View {
        Label(text, systemImage: setup.isConnected ? "checkmark.circle.fill" : "circle.dashed")
            .foregroundStyle(setup.isConnected ? Color.green : Color.secondary)
            .onAppear { setup.refresh() }
    }

    private var text: String {
        var apps: [String] = []
        if setup.desktop == .connected { apps.append("Claude Desktop") }
        if setup.code == .connected { apps.append("Claude Code") }
        if setup.muse == .connected { apps.append("Muse Code") }
        return apps.isEmpty ? "Not connected to Claude" : "Connected to " + ListFormatter.localizedString(byJoining: apps)
    }
}

/// "Connect to Claude…" in the app menu.
struct ClaudeSetupMenuButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Connect to Claude…") {
            openWindow(id: "claude-setup")
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}
