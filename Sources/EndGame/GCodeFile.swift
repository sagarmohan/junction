import Foundation

/// A sliced G-code file, indexed by byte offset so Marlin's
/// "SD printing byte X/Y" report maps to layer, filament and time.
struct GCodeFile {
    let url: URL
    let name: String
    let totalBytes: Int
    let layerCount: Int
    let layerHeights: [Double]          // Z of each layer, index 0 = layer 1
    let totalFilamentMM: Double
    let totalFilamentG: Double?
    let estimatedTotalSeconds: Double?

    // Per-line tables (parallel arrays)
    private let lineStarts: [Int]
    private let lineLayer: [Int32]       // 0 = before first layer
    private let lineFilamentMM: [Float]  // cumulative net extrusion at end of line
    private let lineRemainingSec: [Float] // slicer's remaining time (from M73 R), -1 if unknown

    struct Snapshot {
        let layer: Int
        let filamentMM: Double
        let slicerRemainingSeconds: Double?
    }

    /// State at a byte offset into the file.
    func snapshot(atByte byte: Int) -> Snapshot {
        guard !lineStarts.isEmpty else { return Snapshot(layer: 0, filamentMM: 0, slicerRemainingSeconds: nil) }
        // Largest line start <= byte
        var lo = 0, hi = lineStarts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lineStarts[mid] <= byte { lo = mid } else { hi = mid - 1 }
        }
        let rem = lineRemainingSec[lo]
        return Snapshot(
            layer: Int(lineLayer[lo]),
            filamentMM: Double(lineFilamentMM[lo]),
            slicerRemainingSeconds: rem >= 0 ? Double(rem) : estimatedTotalSeconds
        )
    }

    var filamentGramsPerMM: Double? {
        guard let g = totalFilamentG, totalFilamentMM > 0 else { return nil }
        return g / totalFilamentMM
    }

    // MARK: - Parsing

    static func load(url: URL) throws -> GCodeFile {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return parse(data: data, url: url)
    }

    static func parse(data: Data, url: URL) -> GCodeFile {
        var lineStarts: [Int] = []
        var lineLayer: [Int32] = []
        var lineFilament: [Float] = []
        var lineRemaining: [Float] = []
        lineStarts.reserveCapacity(200_000)
        lineLayer.reserveCapacity(200_000)
        lineFilament.reserveCapacity(200_000)
        lineRemaining.reserveCapacity(200_000)

        var layer: Int32 = 0
        var layerZ: [Double] = []
        var relativeE = false
        var lastAbsE = 0.0
        var cumulativeE = 0.0
        var remaining: Float = -1
        var commentFilamentMM: Double?
        var commentFilamentG: Double?
        var commentTime: Double?
        var sawM73 = false
        // Simple motion-time model (distance / feedrate, no acceleration), used when the
        // file has no M73 remaining-time hints. Scaled to the slicer's total afterwards.
        var x = 0.0, y = 0.0, z = 0.0, feed = 1500.0
        var relativeXYZ = false
        var motionTime = 0.0
        var lineMotionTime: [Float] = []
        lineMotionTime.reserveCapacity(200_000)

        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            let count = bytes.count
            var start = 0
            while start < count {
                var end = start
                while end < count && bytes[end] != 0x0A { end += 1 }
                let line = String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<end]), as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                if line.hasPrefix(";") {
                    if line.hasPrefix(";LAYER_CHANGE") {
                        layer += 1
                    } else if line.hasPrefix(";Z:"), let layerTop = Double(line.dropFirst(3)) {
                        if layerZ.count < Int(layer) { layerZ.append(layerTop) }
                    } else if line.hasPrefix("; filament used [mm] =") {
                        commentFilamentMM = Double(line.split(separator: "=").last?.trimmingCharacters(in: .whitespaces) ?? "")
                    } else if line.hasPrefix("; filament used [g] =") || line.hasPrefix("; total filament used [g] =") {
                        if commentFilamentG == nil {
                            commentFilamentG = Double(line.split(separator: "=").last?.trimmingCharacters(in: .whitespaces) ?? "")
                        }
                    } else if line.hasPrefix("; estimated printing time (normal mode) =") {
                        commentTime = parseDuration(String(line.split(separator: "=").last ?? ""))
                    }
                } else {
                    let code = line.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
                    let words = code.split(separator: " ")
                    if let cmd = words.first {
                        switch cmd {
                        case "G0", "G1", "G2", "G3":
                            if let f = value("F", in: words), f > 0 { feed = f }
                            let nx = relativeXYZ ? x + (value("X", in: words) ?? 0) : (value("X", in: words) ?? x)
                            let ny = relativeXYZ ? y + (value("Y", in: words) ?? 0) : (value("Y", in: words) ?? y)
                            let nz = relativeXYZ ? z + (value("Z", in: words) ?? 0) : (value("Z", in: words) ?? z)
                            var dist = ((nx - x) * (nx - x) + (ny - y) * (ny - y) + (nz - z) * (nz - z)).squareRoot()
                            if dist == 0, let e = value("E", in: words) { dist = abs(e) }
                            motionTime += dist / (feed / 60)
                            x = nx; y = ny; z = nz
                            if let e = value("E", in: words) {
                                if relativeE {
                                    cumulativeE += e
                                } else {
                                    cumulativeE += e - lastAbsE
                                    lastAbsE = e
                                }
                            }
                        case "G92":
                            if let e = value("E", in: words) { lastAbsE = e }
                        case "G4":
                            motionTime += (value("P", in: words) ?? 0) / 1000 + (value("S", in: words) ?? 0)
                        case "G90":
                            relativeXYZ = false
                        case "G91":
                            relativeXYZ = true
                        case "M82":
                            relativeE = false
                        case "M83":
                            relativeE = true
                        case "M73":
                            // PrusaSlicer: M73 P<percent> R<minutes remaining> (normal mode)
                            if value("P", in: words) != nil, let r = value("R", in: words) {
                                remaining = Float(r * 60)
                                sawM73 = true
                            }
                        default:
                            break
                        }
                    }
                }

                lineStarts.append(start)
                lineLayer.append(layer)
                lineFilament.append(Float(cumulativeE))
                lineRemaining.append(remaining)
                lineMotionTime.append(Float(motionTime))
                start = end + 1
            }
        }

        // No M73 hints: spread the slicer's total over the file by modeled motion time.
        if !sawM73 && motionTime > 0 {
            let total = commentTime ?? motionTime
            for i in lineRemaining.indices {
                lineRemaining[i] = Float(total * (1 - Double(lineMotionTime[i]) / motionTime))
            }
        }
        let estimate = commentTime ?? (sawM73 ? nil : (motionTime > 0 ? motionTime : nil))

        return GCodeFile(
            url: url,
            name: url.lastPathComponent,
            totalBytes: data.count,
            layerCount: Int(layer),
            layerHeights: layerZ,
            totalFilamentMM: commentFilamentMM ?? cumulativeE,
            totalFilamentG: commentFilamentG,
            estimatedTotalSeconds: estimate,
            lineStarts: lineStarts,
            lineLayer: lineLayer,
            lineFilamentMM: lineFilament,
            lineRemainingSec: lineRemaining
        )
    }

    private static func value(_ letter: Character, in words: [Substring]) -> Double? {
        for w in words.dropFirst() where w.first == letter {
            return Double(w.dropFirst())
        }
        return nil
    }

    /// Parses "1d 2h 50m 46s" style durations.
    static func parseDuration(_ text: String) -> Double? {
        var total = 0.0
        var found = false
        for part in text.split(separator: " ") {
            guard let unit = part.last, let n = Double(part.dropLast()) else { continue }
            switch unit {
            case "d": total += n * 86_400; found = true
            case "h": total += n * 3_600; found = true
            case "m": total += n * 60; found = true
            case "s": total += n; found = true
            default: break
            }
        }
        return found ? total : nil
    }
}
