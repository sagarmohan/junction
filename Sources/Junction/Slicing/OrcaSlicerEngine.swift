import Foundation

/// Slices with OrcaSlicer's command line:
/// `OrcaSlicer --slice 0 --load-settings "machine.json;process.json" --load-filaments filament.json
///  --outputdir <dir> --export-3mf out.gcode.3mf <models…>`.
/// Orca uses JSON profiles. Junction's three inherit Orca's own Creality Ender-3 V2 system
/// profiles and override the BLTouch start G-code, retraction and Junction's settings.
/// Orca writes `plate_1.gcode` to the output folder; if it doesn't, the G-code is taken
/// out of the `.gcode.3mf`.
struct OrcaSlicerEngine: SlicerEngine {
    let kind = SlicerKind.orca
    let app: URL

    var executable: URL {
        let macOS = app.appendingPathComponent("Contents/MacOS")
        for name in ["OrcaSlicer", "orca-slicer"] {
            let url = macOS.appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        return macOS.appendingPathComponent("OrcaSlicer")
    }

    static let machineParent = "Creality Ender-3 V2 0.4 nozzle"
    static let processParent = "0.20mm Standard @Creality Ender3V2"
    static let filamentParent = "Generic PLA @Creality"

    /// Orca's data folder. Its `system/` subfolder holds the vendor profiles that
    /// "inherits" names are looked up in; Orca fills it the first time the app is opened.
    static var dataDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OrcaSlicer", isDirectory: true)
    }

    enum ProfileStatus: Equatable {
        case ready
        /// Orca has never been opened, so there's no `system/` folder.
        case neverOpened
        /// Orca has been opened, but the Creality Ender-3 V2 profile isn't installed.
        case missingPrinter
    }

    /// Whether Orca's system profiles include the Ender-3 V2 profiles Junction inherits from.
    static func profileStatus() -> ProfileStatus {
        let fm = FileManager.default
        let system = dataDir.appendingPathComponent("system", isDirectory: true)
        guard fm.fileExists(atPath: system.path) else { return .neverOpened }
        let wanted = "\(machineParent).json"
        if fm.fileExists(atPath: system.appendingPathComponent("Creality/machine/\(wanted)").path) { return .ready }
        guard let walker = fm.enumerator(at: system, includingPropertiesForKeys: nil,
                                         options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return .missingPrinter }
        for case let url as URL in walker where url.lastPathComponent == wanted { return .ready }
        // Newer Orca builds may keep vendors packed (e.g. "Creality.opc"); any Creality
        // vendor entry means the profiles are there, and Orca will say if one isn't.
        let top = (try? fm.contentsOfDirectory(atPath: system.path)) ?? []
        return top.contains { $0.hasPrefix("Creality") } ? .ready : .missingPrinter
    }

    static let setupAdvice = "Open OrcaSlicer once, choose Creality › Ender-3 V2 in its setup, then quit it and try again."

    func slice(_ job: SliceJob) async throws -> SliceResult {
        let fm = FileManager.default
        switch Self.profileStatus() {
        case .ready: break
        case .neverOpened:
            throw SlicerError(message: "OrcaSlicer hasn't set up its printer profiles yet. " + Self.setupAdvice)
        case .missingPrinter:
            throw SlicerError(message: "OrcaSlicer doesn't have the Creality Ender-3 V2 profile installed. " + Self.setupAdvice)
        }
        let machine = job.workDir.appendingPathComponent("machine.json")
        let process = job.workDir.appendingPathComponent("process.json")
        let filament = job.workDir.appendingPathComponent("filament.json")
        let outDir = job.workDir.appendingPathComponent("out", isDirectory: true)
        try fm.createDirectory(at: outDir, withIntermediateDirectories: true)
        let profiles = Self.profiles(for: job.settings)
        try Self.writeJSON(profiles.machine, to: machine)
        try Self.writeJSON(profiles.process, to: process)
        try Self.writeJSON(profiles.filament, to: filament)

        let threeMF = outDir.appendingPathComponent("junction.gcode.3mf")
        var args = ["--datadir", Self.dataDir.path,
                    "--slice", "0", "--arrange", "1",
                    "--load-settings", "\(machine.path);\(process.path)",
                    "--load-filaments", filament.path,
                    "--outputdir", outDir.path,
                    "--export-3mf", threeMF.lastPathComponent]
        args += job.models.map(\.path)
        let start = Date()
        let result = await ProcessRunner.run(executable, args)
        let seconds = Date().timeIntervalSince(start)

        var gcode = (try? fm.contentsOfDirectory(at: outDir, includingPropertiesForKeys: nil))?
            .first { $0.pathExtension.lowercased() == "gcode" }
        if gcode == nil, fm.fileExists(atPath: threeMF.path) {
            let extracted = outDir.appendingPathComponent("extracted.gcode")
            let unzip = await ProcessRunner.run(URL(fileURLWithPath: "/bin/sh"),
                ["-c", "/usr/bin/unzip -p \"$0\" Metadata/plate_1.gcode > \"$1\"", threeMF.path, extracted.path])
            if unzip.status == 0, ((try? extracted.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) > 0 {
                gcode = extracted
            }
        }
        guard let gcode else {
            throw SlicerError(message: SlicerOutput.message(from: result.output, slicer: "OrcaSlicer", status: result.status),
                              log: result.output)
        }
        try? fm.removeItem(at: job.output)
        try fm.moveItem(at: gcode, to: job.output)
        return SliceResult(gcode: job.output, log: result.output, seconds: seconds)
    }

    // MARK: - Profiles

    static func profiles(for s: SliceSettings) -> (machine: [String: Any], process: [String: Any], filament: [String: Any]) {
        let base = BaseProfile.shared
        let retract = base["retract_length"] ?? "0.8"
        let retractSpeed = base["retract_speed"] ?? "35"
        let zHop = base["retract_lift"] ?? "0.2"

        let machine: [String: Any] = [
            "type": "machine", "from": "User", "name": "Junction Ender-3 V2 BLTouch",
            "inherits": machineParent,
            "printer_settings_id": "Junction Ender-3 V2 BLTouch",
            "retraction_length": [retract], "retraction_speed": [retractSpeed], "deretraction_speed": [retractSpeed],
            "z_hop": [zHop],
            "machine_start_gcode": startGCode,
            "machine_end_gcode": endGCode,
        ]

        var process: [String: Any] = [
            "type": "process", "from": "User", "name": "Junction process",
            "inherits": processParent,
            "print_settings_id": "Junction process",
            "layer_height": String(format: "%.2f", s.layerHeight),
            "initial_layer_print_height": base["first_layer_height"] ?? "0.2",
            "wall_loops": "\(s.walls)",
            "sparse_infill_density": "\(s.infillPercent)%",
            "sparse_infill_pattern": s.infillPattern.rawValue,
            "enable_support": s.supports == .none ? "0" : "1",
            "support_type": "tree(auto)",
            "support_on_build_plate_only": s.supports == .fromBed ? "1" : "0",
            "brim_type": s.adhesion == .brim ? "outer_only" : "no_brim",
            "brim_width": s.adhesion == .brim ? "5" : "0",
            "skirt_loops": s.adhesion == .skirt ? "1" : "0",
        ]
        if s.speed != .normal {
            let speeds: [(orca: String, prusa: String)] = [
                ("outer_wall_speed", "external_perimeter_speed"), ("inner_wall_speed", "perimeter_speed"),
                ("sparse_infill_speed", "infill_speed"), ("internal_solid_infill_speed", "solid_infill_speed"),
                ("top_surface_speed", "top_solid_infill_speed"), ("support_speed", "support_material_speed"),
                ("gap_infill_speed", "gap_fill_speed"), ("bridge_speed", "bridge_speed"),
            ]
            let reference = base.double("perimeter_speed") ?? 40
            for pair in speeds {
                var mm = reference
                if let v = base[pair.prusa] {
                    if v.hasSuffix("%"), let pct = base.double(pair.prusa) { mm = reference * pct / 100 }
                    else if let d = Double(v) { mm = d }
                }
                process[pair.orca] = String(format: "%.0f", max(10, mm * s.speed.factor))
            }
        }

        let firstNozzle = (base.double("first_layer_temperature") ?? 210) - (base.double("temperature") ?? 205)
        let firstBed = (base.double("first_layer_bed_temperature") ?? 60) - (base.double("bed_temperature") ?? 60)
        let bed = ["\(s.bedTemp)"]
        let bedFirst = ["\(s.bedTemp + Int(firstBed))"]
        let filament: [String: Any] = [
            "type": "filament", "from": "User", "name": "Junction PLA",
            "inherits": filamentParent,
            "filament_settings_id": ["Junction PLA"],
            "nozzle_temperature": ["\(s.nozzleTemp)"],
            "nozzle_temperature_initial_layer": ["\(s.nozzleTemp + Int(firstNozzle))"],
            "hot_plate_temp": bed, "hot_plate_temp_initial_layer": bedFirst,
            "cool_plate_temp": bed, "cool_plate_temp_initial_layer": bedFirst,
            "eng_plate_temp": bed, "eng_plate_temp_initial_layer": bedFirst,
            "textured_plate_temp": bed, "textured_plate_temp_initial_layer": bedFirst,
        ]
        return (machine, process, filament)
    }

    /// The PrusaSlicer profile's BLTouch start G-code, in Orca's placeholder names.
    static var startGCode: String {
        let prusa = (BaseProfile.shared["start_gcode"] ?? "").replacingOccurrences(of: "\\n", with: "\n")
        guard !prusa.isEmpty else {
            return "G90\nM83\nM140 S[bed_temperature_initial_layer_single]\nM104 S150\nM190 S[bed_temperature_initial_layer_single]\nG28\nG29\nM420 S1\nM109 S[nozzle_temperature_initial_layer]\nG92 E0\n"
        }
        return prusa
            .replacingOccurrences(of: "{first_layer_bed_temperature[0]}", with: "[bed_temperature_initial_layer_single]")
            .replacingOccurrences(of: "{first_layer_temperature[0]}", with: "[nozzle_temperature_initial_layer]")
    }

    static let endGCode = """
        {if max_layer_z < printable_height}G1 Z{min(max_layer_z+10, printable_height)} F600 ; move up{endif}
        G1 X5 Y187 F9000 ; present print
        M140 S0 ; bed off
        M104 S0 ; nozzle off
        M107 ; fan off
        M84 X Y E ; motors off
        """

    static func writeJSON(_ object: [String: Any], to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }
}
