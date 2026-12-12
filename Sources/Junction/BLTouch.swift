import SwiftUI

/// BLTouch controls: the probe's Z offset (M851) and a pin check (M280). Like the rest of
/// Printer Control, every command is sent only when the user presses a button, and all of
/// them are locked while a job is active. M280 only moves the probe's pin, never an axis.
extension PrinterModel {
    /// Range accepted for the probe Z offset. A BLTouch sits above the nozzle tip, so the
    /// offset is normally between about −1 and −4 mm.
    static let probeOffsetRange: ClosedRange<Double> = -6...2

    enum ProbePin: String, CaseIterable {
        case selfTest = "Self-test"
        case deploy = "Deploy"
        case stow = "Stow"
        case resetAlarm = "Reset alarm"

        /// BLTouch servo angles: 10 deploy, 90 stow, 120 self-test, 160 alarm release.
        var command: String {
            switch self {
            case .deploy: return "M280 P0 S10"
            case .stow: return "M280 P0 S90"
            case .selfTest: return "M280 P0 S120"
            case .resetAlarm: return "M280 P0 S160"
            }
        }

        var help: String {
            switch self {
            case .selfTest: return "The pin drops and lifts 10 times (M280 P0 S120). Stow when it's done."
            case .deploy: return "Drop the probe pin (M280 P0 S10)"
            case .stow: return "Lift the probe pin (M280 P0 S90)"
            case .resetAlarm: return "Clear a blinking red BLTouch alarm (M280 P0 S160), then Stow"
            }
        }
    }

    /// Reads the probe offset and leveling state from the printer's settings (M503).
    func refreshProbeSettings() {
        // Not while uploading or streaming, nor while SD deletes wait for their "ok"s.
        guard canControl, hostJob?.isActive != true,
              sdDeletion == nil || sdDeletion?.phase == .done else { return }
        send("M503")
    }

    /// Changes the probe Z offset by `delta` mm. It's used from the next homing, which every
    /// print does, and kept after a restart only once saved (M500).
    func adjustProbeOffset(by delta: Double) {
        guard canMove, let current = probeOffsetZ else { return }
        let r = Self.probeOffsetRange
        let z = ((current + delta) * 100).rounded() / 100
        let next = min(max(z, r.lowerBound), r.upperBound)
        guard next != current else { return }
        send(String(format: "M851 Z%.2f", next))
        probeOffsetZ = next
        probeOffsetUnsaved = true
    }

    func probePin(_ action: ProbePin) {
        guard canMove else { return }
        send(action.command)
    }

    /// Picks the probe offset and leveling state out of M503, M851 and M420 replies.
    func parseBLTouchLine(_ raw: String) {
        var line = raw.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("echo:") { line = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces) }

        if let z = Self.probeOffset(in: line) {
            probeOffsetZ = z
        }
        if line.hasPrefix("M420 ") {
            if line.contains("S1") { levelingActive = true } else if line.contains("S0") { levelingActive = false }
        }
        if line.hasPrefix("Bed Leveling ON") { levelingActive = true }
        if line.hasPrefix("Bed Leveling OFF") { levelingActive = false }
        if line.hasPrefix("Settings Stored") { probeOffsetUnsaved = false }
    }

    /// "M851 X-44.00 Y-6.00 Z-2.50" (M503), "Probe Offset X-44.00 Y-6.00 Z-2.50" or
    /// "Probe Z Offset: -2.50" (M851 with no arguments, depending on the Marlin version).
    static func probeOffset(in line: String) -> Double? {
        let patterns = [
            #"^(?:M851|Probe Offset)\b[^Z]*Z\s*:?\s*([-+]?\d+(?:\.\d+)?)"#,
            #"^Probe Z Offset\s*:\s*([-+]?\d+(?:\.\d+)?)"#,
        ]
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let r = Range(m.range(at: 1), in: line) else { continue }
            return Double(line[r])
        }
        return nil
    }
}

/// A bilinear bed mesh from M420 V. `rows[0]` is the front of the bed (lowest Y).
struct BedMesh: Equatable {
    let rows: [[Double?]]

    /// Reads Marlin's grid:
    ///
    ///     Bilinear Leveling Grid:
    ///           0      1      2      3
    ///      0 +0.050 +0.032 -0.010 -0.041
    ///      1 …
    init?(lines: [String]) {
        var found: [(Int, [Double?])] = []
        for raw in lines {
            let tokens = raw.split(separator: " ").map(String.init)
            guard tokens.count >= 3, let index = Int(tokens[0]),
                  tokens.dropFirst().contains(where: { $0.contains(".") }) else { continue }
            let values = tokens.dropFirst().map { Double($0) }
            // A row is numbers, with "=====" or "nan" for points that weren't probed.
            guard values.contains(where: { $0 != nil }) else { continue }
            found.append((index, values))
        }
        guard found.count >= 2 else { return nil }
        let width = found.map(\.1.count).max() ?? 0
        rows = found.sorted { $0.0 < $1.0 }.map { $0.1 + Array(repeating: nil, count: width - $0.1.count) }
    }

    var values: [Double] { rows.flatMap { $0.compactMap { $0 } } }
    var low: Double { values.min() ?? 0 }
    var high: Double { values.max() ?? 0 }
    var spread: Double { high - low }
}

/// The mesh as a grid of coloured squares: blue where the bed is low, red where it's high,
/// seen from above with the front of the bed at the bottom.
struct BedMeshMap: View {
    let mesh: BedMesh

    var body: some View {
        let scale = max(abs(mesh.low), abs(mesh.high), 0.05)
        VStack(alignment: .leading, spacing: 8) {
            Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                ForEach(Array(mesh.rows.enumerated().reversed()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, value in
                            cell(value, scale: scale)
                        }
                    }
                }
            }
            HStack(spacing: 12) {
                Text("Back of the bed is at the top.")
                Spacer()
                Text(String(format: "Lowest %+.3f  ·  Highest %+.3f  ·  Spread %.3f mm",
                            mesh.low, mesh.high, mesh.spread))
                    .monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func cell(_ value: Double?, scale: Double) -> some View {
        let t = (value ?? 0) / scale
        let color: Color = value == nil ? .gray.opacity(0.3)
            : t < 0 ? Color.blue.opacity(0.15 + 0.75 * min(-t, 1))
            : Color.red.opacity(0.15 + 0.75 * min(t, 1))
        return Text(value.map { String(format: "%+.2f", $0) } ?? "—")
            .font(.system(size: 11, design: .monospaced))
            .frame(minWidth: 52, minHeight: 30)
            .frame(maxWidth: .infinity)
            .background(color, in: RoundedRectangle(cornerRadius: 4))
    }
}
