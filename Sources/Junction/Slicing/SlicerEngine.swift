import Foundation
import AppKit
import Observation

// Junction doesn't contain a slicer. It runs one the user installed (PrusaSlicer or
// OrcaSlicer, both AGPL-3.0) through its command line. Everything slicer-specific lives
// behind `SlicerEngine`, so an engine can be added or removed without touching the UI.

enum SlicerKind: String, Codable, CaseIterable, Identifiable {
    case prusa, orca
    var id: Self { self }

    var name: String {
        switch self {
        case .prusa: return "PrusaSlicer"
        case .orca: return "OrcaSlicer"
        }
    }

    var blurb: String {
        switch self {
        case .prusa: return "Uses your tuned Ender 3 V2 3D Printer profile and adds the time hints Junction uses for progress."
        case .orca: return "Feels like Bambu Studio, with good tree supports. Junction's settings are mapped onto its Ender 3 V2 3D Printer profile."
        }
    }

    var bundleIDs: [String] {
        switch self {
        case .prusa: return ["com.prusa3d.slic3r", "com.prusa3d.PrusaSlicer"]
        case .orca: return ["com.softfever3d.orca-slicer", "com.softfever.orcaslicer"]
        }
    }

    var appNames: [String] {
        switch self {
        case .prusa: return ["PrusaSlicer.app", "Original Prusa Drivers/PrusaSlicer.app"]
        case .orca: return ["OrcaSlicer.app"]
        }
    }

    /// GitHub repository that publishes the official macOS builds.
    var githubRepo: String {
        switch self {
        case .prusa: return "prusa3d/PrusaSlicer"
        case .orca: return "SoftFever/OrcaSlicer"
        }
    }

    /// The slicer's own download page. The App Store build sends people here instead of
    /// installing the slicer itself (App Store rule 2.4.5).
    var downloadPage: URL {
        switch self {
        case .prusa: return URL(string: "https://www.prusa3d.com/page/prusaslicer_424/")!
        case .orca: return URL(string: "https://github.com/SoftFever/OrcaSlicer/releases/latest")!
        }
    }

    func engine(app: URL) -> SlicerEngine {
        switch self {
        case .prusa: return PrusaSlicerEngine(app: app)
        case .orca: return OrcaSlicerEngine(app: app)
        }
    }

    /// The installed app, if any.
    func findApp() -> URL? {
        for id in bundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return url }
        }
        let fm = FileManager.default
        let dirs = [URL(fileURLWithPath: "/Applications"),
                    fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        for dir in dirs {
            for name in appNames {
                let url = dir.appendingPathComponent(name)
                if fm.fileExists(atPath: url.path) { return url }
            }
        }
        return nil
    }
}

/// What to slice: meshes already moved, rotated and scaled by Junction, as binary STLs.
struct SliceJob {
    var name: String
    var models: [URL]
    var settings: SliceSettings
    /// Where the finished G-code goes.
    var output: URL
    /// A scratch folder the engine may use; deleted afterwards.
    var workDir: URL
}

struct SliceResult {
    var gcode: URL
    var log: String
    var seconds: Double
}

struct SlicerError: LocalizedError {
    var message: String
    var log: String = ""
    var errorDescription: String? { message }
}

protocol SlicerEngine {
    var kind: SlicerKind { get }
    var app: URL { get }
    /// The command-line binary inside the app.
    var executable: URL { get }
    func version() async -> String?
    func slice(_ job: SliceJob) async throws -> SliceResult
}

extension SlicerEngine {
    func version() async -> String? {
        let info = app.appendingPathComponent("Contents/Info.plist")
        guard let dict = NSDictionary(contentsOf: info) else { return nil }
        return dict["CFBundleShortVersionString"] as? String
    }
}

enum SlicerPaths {
    static let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Junction/Slicing", isDirectory: true)
    static let output = root.appendingPathComponent("Output", isDirectory: true)

    static func newWorkDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("junction-slice-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

/// Turns a slicer's console output into an error message worth showing.
enum SlicerOutput {
    /// Generic last lines that say nothing about the cause.
    static let generic = ["run found error, exit"]

    static func message(from output: String, slicer: String, status: Int32) -> String {
        let lines = output.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !generic.contains($0.lowercased()) }
        let keywords = ["error", "can not", "cannot", "can't", "failed", "invalid", "not found", "outside", "empty"]
        let hit = lines.last { line in keywords.contains { line.localizedCaseInsensitiveContains($0) } } ?? lines.last
        guard var text = hit else { return "\(slicer) stopped with code \(status) and gave no reason." }
        // "operator(): can not resolve …" → "can not resolve …"
        if let r = text.range(of: "^[A-Za-z_:<>()~]+\\(\\): ", options: .regularExpression) { text.removeSubrange(r) }
        if text.count > 300 { text = String(text.prefix(300)) + "…" }
        return "\(slicer): \(text)"
    }
}

/// Runs a command off the main thread and returns its exit status and combined output.
enum ProcessRunner {
    static func run(_ executable: URL, _ args: [String], timeout: TimeInterval = 600) async -> (status: Int32, output: String) {
        await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = executable
            process.arguments = args
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            process.standardInput = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                return (Int32(-1), error.localizedDescription)
            }
            let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            killer.cancel()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }.value
    }
}

/// The chosen slicer and where it's installed. Shown in Settings › Slicer.
@MainActor
@Observable
final class SlicerIntegration {
    static let shared = SlicerIntegration()

    enum TestState: Equatable {
        case notRun, running, passed(String), failed(String)
    }

    var kind: SlicerKind {
        didSet {
            UserDefaults.standard.set(kind.rawValue, forKey: "slicerKind")
            appURL = savedApp(for: kind) ?? kind.findApp()
            test = .notRun
        }
    }
    private(set) var appURL: URL?
    private(set) var version: String?
    var test: TestState = .notRun

    private init() {
        let saved = UserDefaults.standard.string(forKey: "slicerKind").flatMap(SlicerKind.init(rawValue:))
        let kind = saved ?? .prusa
        self.kind = kind
        appURL = nil
        appURL = savedApp(for: kind) ?? kind.findApp()
        refreshVersion()
    }

    var engine: SlicerEngine? { appURL.map { kind.engine(app: $0) } }
    var isReady: Bool { engine != nil }

    /// For OrcaSlicer: whether its own printer profiles are set up (it needs one launch first).
    private(set) var orcaProfiles: OrcaSlicerEngine.ProfileStatus = .ready

    /// The installed slicer still needs something done in its own app before it can slice.
    var needsFirstLaunch: Bool { kind == .orca && isReady && orcaProfiles != .ready }

    /// Opens the slicer app, e.g. so Orca can run its first-launch setup.
    func openSlicerApp() {
        guard let appURL else { return }
        NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
    }

    /// "PrusaSlicer 2.9.7", or just the name when the version is unknown.
    var label: String { [kind.name, version].compactMap { $0 }.joined(separator: " ") }

    func useApp(_ url: URL) {
        appURL = url
        UserDefaults.standard.set(url.path, forKey: "slicerApp.\(kind.rawValue)")
        test = .notRun
        refreshVersion()
    }

    func refresh() {
        appURL = savedApp(for: kind) ?? kind.findApp()
        refreshVersion()
    }

    private func savedApp(for kind: SlicerKind) -> URL? {
        guard let path = UserDefaults.standard.string(forKey: "slicerApp.\(kind.rawValue)"),
              FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    private func refreshVersion() {
        orcaProfiles = kind == .orca ? OrcaSlicerEngine.profileStatus() : .ready
        version = nil
        guard let engine else { return }
        Task { self.version = await engine.version() }
    }

    /// Slices a 20 mm cube with the standard preset. Nothing goes to the printer.
    func runTest() async {
        guard let engine else { test = .failed("\(kind.name) isn't installed yet."); return }
        test = .running
        do {
            let work = try SlicerPaths.newWorkDir()
            defer { try? FileManager.default.removeItem(at: work) }
            let cube = work.appendingPathComponent("cube.stl")
            try Mesh.cube(size: 20).writeBinarySTL(to: cube)
            let job = SliceJob(name: "Test cube", models: [cube], settings: PresetStore.shared.standard.settings,
                               output: work.appendingPathComponent("cube.gcode"), workDir: work)
            let result = try await engine.slice(job)
            let file = try GCodeFile.load(url: result.gcode)
            guard file.layerCount > 10 else { throw SlicerError(message: "The test cube came out with only \(file.layerCount) layers.") }
            test = .passed(String(format: "Sliced a 20 mm cube in %.1f s: %d layers.", result.seconds, file.layerCount))
        } catch {
            test = .failed(error.localizedDescription)
        }
    }
}
