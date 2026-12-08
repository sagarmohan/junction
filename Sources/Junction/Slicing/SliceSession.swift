import Foundation
import AppKit
import Observation
import simd

/// One model on the bed in the Slice window.
struct SliceModel: Identifiable {
    let id = UUID()
    var name: String
    var source: URL
    var original: Mesh
    var rotation = SIMD3<Int>(0, 0, 0)   // quarter turns about x, y, z
    var scalePercent: Double = 100
    /// The mesh as it will be sliced: rotated, scaled and standing on the bed.
    private(set) var placed: Mesh

    init(name: String, source: URL, mesh: Mesh) {
        self.name = name
        self.source = source
        self.original = mesh
        self.placed = mesh.transformed(rotation: .zero, scale: 1)
    }

    mutating func update() {
        placed = original.transformed(rotation: rotation, scale: Float(scalePercent / 100))
    }

    var size: SIMD3<Float> { placed.size }
}

/// The Slice window's state: models, settings, and the last slice.
///
/// Other parts of Junction (and the model library) hand models over with
/// `SliceSession.shared.open(_:name:source:)`, or by posting
/// `.junctionOpenModelForSlicing` with userInfo `["url": URL, "name": String, "source": String]`
/// after `openWindow(id: "slice")`.
@MainActor
@Observable
final class SliceSession {
    static let shared = SliceSession()

    /// The Ender 3 V2's printable area (bed_shape 5…215 × 0…220, 250 mm tall).
    static let bedSize = SIMD3<Float>(210, 220, 250)

    enum Status: Equatable {
        case idle
        case loading(String)
        case slicing
        case sliced
        case failed(String)
    }

    private(set) var models: [SliceModel] = []
    var selection: SliceModel.ID?
    private(set) var status: Status = .idle
    /// Bumped whenever the models change, so the 3D view rebuilds.
    private(set) var revision = 0

    var presetID: UUID?
    var settings = SliceSettings() {
        didSet { if settings != oldValue { invalidate() } }
    }

    /// The last slice, kept until the models or settings change.
    private(set) var result: GCodeFile?
    private(set) var resultURL: URL?
    private(set) var slicedAt: Date?
    private(set) var lastLog = ""
    private(set) var queuedName: String?

    @ObservationIgnored private var observer: NSObjectProtocol?

    private init() {
        let standard = PresetStore.shared.standard
        presetID = standard.id
        settings = standard.settings
        observer = NotificationCenter.default.addObserver(forName: .junctionOpenModelForSlicing, object: nil, queue: .main) { note in
            guard let url = note.userInfo?["url"] as? URL else { return }
            let name = note.userInfo?["name"] as? String
            let source = note.userInfo?["source"] as? String ?? "Library"
            MainActor.assumeIsolated { SliceSession.shared.open(url, name: name, source: source) }
        }
    }

    // MARK: - Presets

    var preset: SlicePreset? { PresetStore.shared.preset(presetID) }
    var isEdited: Bool { preset.map { $0.settings != settings } ?? true }

    func choosePreset(_ id: UUID) {
        guard let p = PresetStore.shared.preset(id) else { return }
        presetID = id
        settings = p.settings
    }

    func saveAsPreset(_ name: String) {
        let p = PresetStore.shared.save(name: name, settings: settings)
        presetID = p.id
    }

    // MARK: - Models

    var selected: SliceModel? { models.first { $0.id == selection } ?? models.first }

    /// Loads a model file (STL, OBJ or 3MF) onto the bed.
    func open(_ url: URL, name: String? = nil, source: String = "Finder") {
        guard Mesh.extensions.contains(url.pathExtension.lowercased()) else {
            status = .failed("\(url.lastPathComponent) isn't an STL, OBJ or 3MF model.")
            return
        }
        let display = name ?? url.deletingPathExtension().lastPathComponent
        status = .loading(display)
        let scoped = url.startAccessingSecurityScopedResource()
        Task.detached(priority: .userInitiated) {
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let mesh = try Mesh.load(url: url)
                await MainActor.run {
                    let session = SliceSession.shared
                    let model = SliceModel(name: display, source: url, mesh: mesh)
                    session.models.append(model)
                    session.selection = model.id
                    session.status = .idle
                    session.invalidate()
                }
            } catch {
                await MainActor.run { SliceSession.shared.status = .failed(error.localizedDescription) }
            }
        }
    }

    func remove(_ id: SliceModel.ID) {
        models.removeAll { $0.id == id }
        if selection == id { selection = models.first?.id }
        invalidate()
    }

    func rotate(_ id: SliceModel.ID, axis: Int) {
        change(id) { $0.rotation[axis] = ($0.rotation[axis] + 1) % 4 }
    }

    func setScale(_ id: SliceModel.ID, percent: Double) {
        change(id) { $0.scalePercent = min(max(percent, 5), 1000) }
    }

    func resetTransform(_ id: SliceModel.ID) {
        change(id) { $0.rotation = .zero; $0.scalePercent = 100 }
    }

    private func change(_ id: SliceModel.ID, _ body: (inout SliceModel) -> Void) {
        guard let i = models.firstIndex(where: { $0.id == id }) else { return }
        body(&models[i])
        models[i].update()
        invalidate()
    }

    func fits(_ model: SliceModel) -> Bool {
        let s = model.size
        return s.x <= Self.bedSize.x && s.y <= Self.bedSize.y && s.z <= Self.bedSize.z
    }

    var allFit: Bool { models.allSatisfy(fits) }

    /// Positions for the bed preview: a row (wrapping) centred on the bed.
    /// The slicer arranges the models itself; this is only a preview.
    var layout: [SliceModel.ID: SIMD2<Float>] {
        var out: [SliceModel.ID: SIMD2<Float>] = [:]
        let gap: Float = 8
        var rows: [[SliceModel]] = [[]]
        var rowWidth: Float = 0
        for m in models {
            if rowWidth > 0, rowWidth + gap + m.size.x > Self.bedSize.x { rows.append([]); rowWidth = 0 }
            rows[rows.count - 1].append(m)
            rowWidth += (rowWidth > 0 ? gap : 0) + m.size.x
        }
        let rowDepths = rows.map { $0.map(\.size.y).max() ?? 0 }
        let totalDepth = rowDepths.reduce(0, +) + gap * Float(max(rows.count - 1, 0))
        var y = totalDepth / 2
        for (r, row) in rows.enumerated() {
            let width = row.map(\.size.x).reduce(0, +) + gap * Float(max(row.count - 1, 0))
            var x = -width / 2
            for m in row {
                out[m.id] = SIMD2(x + m.size.x / 2, y - rowDepths[r] / 2)
                x += m.size.x + gap
            }
            y -= rowDepths[r] + gap
        }
        return out
    }

    private func invalidate() {
        revision += 1
        if status == .sliced { status = .idle }
        result = nil
        resultURL = nil
        queuedName = nil
    }

    // MARK: - Slicing

    var jobName: String {
        switch models.count {
        case 0: return "Untitled"
        case 1: return models[0].name
        default: return "\(models[0].name) + \(models.count - 1) more"
        }
    }

    var canSlice: Bool {
        !models.isEmpty && allFit && status != .slicing && SlicerIntegration.shared.isReady
    }

    /// Slices the models with the chosen settings; with `addToQueue`, the G-code goes into the Print Queue.
    func slice(addToQueue: Bool) async {
        if addToQueue, let url = resultURL, result != nil {
            enqueue(url)
            return
        }
        guard let engine = SlicerIntegration.shared.engine else {
            status = .failed("Set up a slicer in Settings first.")
            return
        }
        guard canSlice else { return }
        status = .slicing
        let models = self.models
        let settings = self.settings
        let name = jobName
        let revision = self.revision
        do {
            let work = try SlicerPaths.newWorkDir()
            defer { try? FileManager.default.removeItem(at: work) }
            var files: [URL] = []
            for (i, m) in models.enumerated() {
                let url = work.appendingPathComponent("model\(i + 1).stl")
                try m.placed.writeBinarySTL(to: url)
                files.append(url)
            }
            try FileManager.default.createDirectory(at: SlicerPaths.output, withIntermediateDirectories: true)
            let safe = name.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
            let output = SlicerPaths.output.appendingPathComponent("\(safe).gcode")
            let job = SliceJob(name: name, models: files, settings: settings, output: output, workDir: work)
            let sliced = try await engine.slice(job)
            lastLog = sliced.log
            let file = try await Task.detached(priority: .userInitiated) { try GCodeFile.load(url: sliced.gcode) }.value
            // Ignore a result for models or settings that changed while slicing.
            guard revision == self.revision else { status = .idle; return }
            result = file
            resultURL = sliced.gcode
            slicedAt = Date()
            status = .sliced
            if addToQueue { enqueue(sliced.gcode) }
        } catch {
            if let e = error as? SlicerError, !e.log.isEmpty { lastLog = e.log }
            status = .failed(error.localizedDescription)
        }
    }

    private func enqueue(_ url: URL) {
        let item = PrintQueue.shared.add(url, name: jobName,
                                         note: "Sliced in Junction with \(SlicerIntegration.shared.kind.name): \(settings.summary)",
                                         source: "Junction")
        queuedName = item?.name
    }

    /// Opens the models in the slicer app itself, for settings Junction doesn't show.
    func openInSlicerApp() {
        guard let app = SlicerIntegration.shared.appURL, !models.isEmpty else { return }
        let urls = models.map(\.source)
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}

extension Notification.Name {
    /// Posted (e.g. by the model library) to load a model into the Slice window.
    static let junctionOpenModelForSlicing = Notification.Name("JunctionOpenModelForSlicing")
}
