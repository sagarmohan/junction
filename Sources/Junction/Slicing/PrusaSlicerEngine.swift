import Foundation

/// Slices with PrusaSlicer's command line:
/// `PrusaSlicer --export-gcode --load <profile.ini> --output <out.gcode> <models…>`.
/// The profile is the base Ender 3 V2 config bundle with Junction's settings written in.
struct PrusaSlicerEngine: SlicerEngine {
    let kind = SlicerKind.prusa
    let app: URL

    var executable: URL {
        let macOS = app.appendingPathComponent("Contents/MacOS")
        for name in ["PrusaSlicer", "prusa-slicer"] {
            let url = macOS.appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        return macOS.appendingPathComponent("PrusaSlicer")
    }

    func slice(_ job: SliceJob) async throws -> SliceResult {
        let profile = job.workDir.appendingPathComponent("junction.ini")
        try Self.profileText(for: job.settings).write(to: profile, atomically: true, encoding: .utf8)
        try? FileManager.default.removeItem(at: job.output)

        var args = ["--export-gcode", "--load", profile.path, "--output", job.output.path]
        args += job.models.map(\.path)
        let start = Date()
        let result = await ProcessRunner.run(executable, args)
        let seconds = Date().timeIntervalSince(start)
        guard result.status == 0, FileManager.default.fileExists(atPath: job.output.path) else {
            throw SlicerError(message: Self.errorLine(result.output) ?? "PrusaSlicer stopped with code \(result.status).",
                              log: result.output)
        }
        return SliceResult(gcode: job.output, log: result.output, seconds: seconds)
    }

    /// The base profile with `settings` applied.
    static func profileText(for s: SliceSettings) -> String {
        let base = BaseProfile.shared
        var o: [String: String] = [:]
        o["layer_height"] = String(format: "%.2f", s.layerHeight)
        o["perimeters"] = "\(s.walls)"
        o["fill_density"] = "\(s.infillPercent)%"
        o["fill_pattern"] = s.infillPattern.rawValue

        o["support_material"] = s.supports == .none ? "0" : "1"
        o["support_material_auto"] = "1"
        o["support_material_buildplate_only"] = s.supports == .fromBed ? "1" : "0"
        if s.supports != .none { o["support_material_style"] = "organic" }

        switch s.adhesion {
        case .none: o["skirts"] = "0"; o["brim_width"] = "0"
        case .skirt: o["skirts"] = "1"; o["brim_width"] = "0"
        case .brim: o["skirts"] = "0"; o["brim_width"] = "5"
        }

        // Keep the profile's first-layer offsets (210/205 → +5 °C on the first layer).
        let firstNozzle = (base.double("first_layer_temperature") ?? 210) - (base.double("temperature") ?? 205)
        let firstBed = (base.double("first_layer_bed_temperature") ?? 60) - (base.double("bed_temperature") ?? 60)
        o["temperature"] = "\(s.nozzleTemp)"
        o["first_layer_temperature"] = "\(s.nozzleTemp + Int(firstNozzle))"
        o["bed_temperature"] = "\(s.bedTemp)"
        o["first_layer_bed_temperature"] = "\(s.bedTemp + Int(firstBed))"

        if s.speed != .normal {
            for key in ["perimeter_speed", "external_perimeter_speed", "small_perimeter_speed", "infill_speed",
                        "solid_infill_speed", "top_solid_infill_speed", "support_material_speed",
                        "bridge_speed", "gap_fill_speed"] {
                // Speeds given as a percentage follow the one they're based on.
                guard let value = base[key], !value.hasSuffix("%"), let mm = Double(value) else { continue }
                o[key] = String(format: "%.0f", max(10, mm * s.speed.factor))
            }
        }

        // What Junction relies on when it reads the G-code back.
        o["remaining_times"] = "1"
        o["binary_gcode"] = "0"
        return base.text(with: o)
    }

    /// The most useful line of PrusaSlicer's output for an error message.
    static func errorLine(_ output: String) -> String? {
        let lines = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.last { $0.localizedCaseInsensitiveContains("error") || $0.localizedCaseInsensitiveContains("outside") }
            ?? lines.last { !$0.isEmpty }
    }
}
