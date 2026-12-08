import Foundation
import Observation

// The few settings Junction shows in the Slice window. Everything else comes from the
// base Ender 3 V2 profile (`ender3v2_bltouch_dd_pla.ini`), which each engine turns into
// its own format.

enum SupportMode: String, Codable, CaseIterable, Identifiable {
    case none, fromBed, everywhere
    var id: Self { self }
    var label: String {
        switch self {
        case .none: return "None"
        case .fromBed: return "From bed"
        case .everywhere: return "Everywhere"
        }
    }
}

enum Adhesion: String, Codable, CaseIterable, Identifiable {
    case none, skirt, brim
    var id: Self { self }
    var label: String { rawValue.capitalized }
}

enum SpeedMode: String, Codable, CaseIterable, Identifiable {
    case gentle, normal, fast
    var id: Self { self }
    var label: String { rawValue.capitalized }
    /// Applied to the profile's print speeds (not travel or first layer).
    var factor: Double {
        switch self {
        case .gentle: return 0.7
        case .normal: return 1
        case .fast: return 1.25
        }
    }
}

/// Infill patterns that both PrusaSlicer and OrcaSlicer have, under the same names.
enum InfillPattern: String, Codable, CaseIterable, Identifiable {
    case grid, gyroid, cubic, honeycomb, lightning
    var id: Self { self }
    var label: String { rawValue.capitalized }
}

struct SliceSettings: Codable, Equatable {
    var layerHeight: Double = 0.20
    var walls: Int = 3
    var infillPercent: Int = 15
    var infillPattern: InfillPattern = .grid
    var supports: SupportMode = .none
    var adhesion: Adhesion = .skirt
    var nozzleTemp: Int = 205
    var bedTemp: Int = 60
    var speed: SpeedMode = .normal

    static let layerHeights: [Double] = [0.12, 0.16, 0.20, 0.28]

    /// The defaults of the base profile.
    static var profileDefaults: SliceSettings {
        let p = BaseProfile.shared
        var s = SliceSettings()
        if let v = p.double("layer_height") { s.layerHeight = v }
        if let v = p.double("perimeters") { s.walls = Int(v) }
        if let v = p.double("fill_density") { s.infillPercent = Int(v.rounded()) }
        if let v = p["fill_pattern"].flatMap(InfillPattern.init(rawValue:)) { s.infillPattern = v }
        if p.double("support_material") == 1 {
            s.supports = p.double("support_material_buildplate_only") == 1 ? .fromBed : .everywhere
        }
        if let brim = p.double("brim_width"), brim > 0 {
            s.adhesion = .brim
        } else if let skirts = p.double("skirts") {
            s.adhesion = skirts > 0 ? .skirt : .none
        }
        if let v = p.double("temperature") { s.nozzleTemp = Int(v) }
        if let v = p.double("bed_temperature") { s.bedTemp = Int(v) }
        return s
    }

    /// One line for the queue: "0.20 mm · 3 walls · 15% grid · brim".
    var summary: String {
        var parts = [String(format: "%.2f mm", layerHeight), "\(walls) walls", "\(infillPercent)% \(infillPattern.rawValue)"]
        if supports != .none { parts.append("supports \(supports.label.lowercased())") }
        if adhesion != .none { parts.append(adhesion.rawValue) }
        parts.append("\(nozzleTemp)/\(bedTemp) °C")
        if speed != .normal { parts.append(speed.rawValue) }
        return parts.joined(separator: " · ")
    }
}

struct SlicePreset: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var settings: SliceSettings
    var builtIn: Bool
}

/// Built-in presets plus the ones saved in the Slice window, stored in
/// `~/Library/Application Support/Junction/Slicing/presets.json`.
@MainActor
@Observable
final class PresetStore {
    static let shared = PresetStore()

    private(set) var presets: [SlicePreset] = []

    static let file = SlicerPaths.root.appendingPathComponent("presets.json")

    private init() {
        let base = SliceSettings.profileDefaults
        var fine = base; fine.layerHeight = 0.12; fine.speed = .gentle
        var draft = base; draft.layerHeight = 0.28; draft.walls = 2; draft.infillPercent = 10
        var strong = base; strong.walls = 4; strong.infillPercent = 40; strong.infillPattern = .gyroid
        presets = [
            SlicePreset(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "Standard 0.20 mm", settings: base, builtIn: true),
            SlicePreset(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Fine 0.12 mm", settings: fine, builtIn: true),
            SlicePreset(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, name: "Draft 0.28 mm", settings: draft, builtIn: true),
            SlicePreset(id: UUID(uuidString: "00000000-0000-0000-0000-000000000004")!, name: "Strong", settings: strong, builtIn: true),
        ]
        if let data = try? Data(contentsOf: Self.file),
           let saved = try? JSONDecoder().decode([SlicePreset].self, from: data) {
            presets += saved.filter { !$0.builtIn }
        }
    }

    var standard: SlicePreset { presets[0] }

    func preset(_ id: UUID?) -> SlicePreset? { presets.first { $0.id == id } }

    /// Saves a new preset, or replaces the user preset with the same name.
    @discardableResult
    func save(name: String, settings: SliceSettings) -> SlicePreset {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let i = presets.firstIndex(where: { !$0.builtIn && $0.name == trimmed }) {
            presets[i].settings = settings
            persist()
            return presets[i]
        }
        let preset = SlicePreset(id: UUID(), name: trimmed, settings: settings, builtIn: false)
        presets.append(preset)
        persist()
        return preset
    }

    func delete(_ id: UUID) {
        presets.removeAll { $0.id == id && !$0.builtIn }
        persist()
    }

    private func persist() {
        try? FileManager.default.createDirectory(at: SlicerPaths.root, withIntermediateDirectories: true)
        let user = presets.filter { !$0.builtIn }
        if let data = try? JSONEncoder().encode(user) {
            try? data.write(to: Self.file, options: .atomic)
        }
    }
}

/// The base PrusaSlicer config bundle for the Ender 3 V2 (BLTouch, direct drive, PLA),
/// kept as ordered `key = value` lines so it can be written back with changes.
struct BaseProfile {
    static let shared = BaseProfile.load()
    static let fileName = "ender3v2_bltouch_dd_pla.ini"

    let lines: [(key: String, value: String)]
    private let index: [String: String]

    init(text: String) {
        var lines: [(String, String)] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            guard !line.hasPrefix("#"), let eq = line.range(of: " = ") ?? line.range(of: "=") else { continue }
            let key = line[..<eq.lowerBound].trimmingCharacters(in: .whitespaces)
            let value = String(line[eq.upperBound...]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            lines.append((key, value))
        }
        self.lines = lines
        self.index = Dictionary(lines.map { ($0.0, $0.1) }, uniquingKeysWith: { _, last in last })
    }

    subscript(key: String) -> String? { index[key] }

    /// The number in a value such as "15%", "0.2" or "40".
    func double(_ key: String) -> Double? {
        guard var v = index[key] else { return nil }
        if v.hasSuffix("%") { v.removeLast() }
        return Double(v)
    }

    /// The bundled copy in Junction.app, or the repository's when run with `swift run`.
    static func load() -> BaseProfile {
        var candidates: [URL] = []
        if let url = Bundle.main.url(forResource: "ender3v2_bltouch_dd_pla", withExtension: "ini") { candidates.append(url) }
        let exe = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        var dir = exe.deletingLastPathComponent()
        for _ in 0..<5 {
            candidates.append(dir.appendingPathComponent(fileName))
            dir = dir.deletingLastPathComponent()
        }
        for url in candidates {
            if let text = try? String(contentsOf: url, encoding: .utf8) { return BaseProfile(text: text) }
        }
        return BaseProfile(text: "")
    }

    /// The profile's text with `overrides` applied (keys not in the profile are added).
    func text(with overrides: [String: String]) -> String {
        var seen = Set<String>()
        var out: [String] = []
        for (key, value) in lines {
            if let new = overrides[key] {
                out.append("\(key) = \(new)")
                seen.insert(key)
            } else {
                out.append("\(key) = \(value)")
            }
        }
        for key in overrides.keys.sorted() where !seen.contains(key) {
            out.append("\(key) = \(overrides[key]!)")
        }
        return out.joined(separator: "\n") + "\n"
    }
}
