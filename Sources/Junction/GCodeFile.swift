import Foundation

/// A sliced G-code file, indexed by byte offset so Marlin's
/// "SD printing byte X/Y" report maps to layer, filament and time.
struct GCodeFile {
    let id = UUID()
    let url: URL
    let name: String
    let totalBytes: Int
    let layerCount: Int
    let layerHeights: [Double]          // Z of each layer, index 0 = layer 1
    let totalFilamentMM: Double
    let totalFilamentG: Double?
    let estimatedTotalSeconds: Double?
    /// The slicer's filament colour (`; filament_colour = #RRGGBB`), when it set a real one.
    let filamentColorHex: String?
    /// Extrusion moves, for the 3D view.
    let toolpath: Toolpath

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

    /// Reads and parses a file, reusing a recent parse of the same unchanged file (the
    /// queue reads its files in the background, so opening one later is instant).
    static func load(url: URL) throws -> GCodeFile {
        let key = GCodeCache.key(for: url)
        if let key, let cached = GCodeCache.shared.file(for: key) { return cached }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let file = parse(data: data, url: url)
        if let key { GCodeCache.shared.store(file, for: key) }
        return file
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
        var commentColor: String?
        var sawM73 = false
        // Simple motion-time model (distance / feedrate, no acceleration), used when the
        // file has no M73 remaining-time hints. Scaled to the slicer's total afterwards.
        var x = 0.0, y = 0.0, z = 0.0, feed = 1500.0
        var relativeXYZ = false
        var motionTime = 0.0
        var lineMotionTime: [Float] = []
        lineMotionTime.reserveCapacity(200_000)
        var path = Toolpath()
        var feature: UInt8 = 0
        var extrusionWidth: Float = 0.45
        var layerHeight: Float = 0.2

        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            let count = bytes.count
            var start = 0
            while start < count {
                var end = start
                while end < count && bytes[end] != 0x0A { end += 1 }
                // Trim spaces, tabs and \r by byte, which is much cheaper than trimming a String.
                var lo = start, hi = end
                while lo < hi && (bytes[lo] == 0x20 || bytes[lo] == 0x09) { lo += 1 }
                while hi > lo && (bytes[hi - 1] == 0x20 || bytes[hi - 1] == 0x09 || bytes[hi - 1] == 0x0D) { hi -= 1 }
                let line = String(decoding: UnsafeBufferPointer(rebasing: bytes[lo..<hi]), as: UTF8.self)

                if line.hasPrefix(";") {
                    if line.hasPrefix(";LAYER_CHANGE") {
                        layer += 1
                    } else if line.hasPrefix(";TYPE:") {
                        feature = Toolpath.feature(named: String(line.dropFirst(6)))
                    } else if line.hasPrefix(";WIDTH:"), let w = Float(line.dropFirst(7)), w > 0 {
                        extrusionWidth = w
                    } else if line.hasPrefix(";HEIGHT:"), let h = Float(line.dropFirst(8)), h > 0 {
                        layerHeight = h
                    } else if line.hasPrefix(";Z:"), let layerTop = Double(line.dropFirst(3)) {
                        if layerZ.count < Int(layer) { layerZ.append(layerTop) }
                    } else if line.hasPrefix("; filament used [mm] =") {
                        commentFilamentMM = Double(line.split(separator: "=").last?.trimmingCharacters(in: .whitespaces) ?? "")
                    } else if line.hasPrefix("; filament used [g] =") || line.hasPrefix("; total filament used [g] =") {
                        if commentFilamentG == nil {
                            commentFilamentG = Double(line.split(separator: "=").last?.trimmingCharacters(in: .whitespaces) ?? "")
                        }
                    } else if commentColor == nil, line.hasPrefix("; filament_colour =") {
                        commentColor = Self.filamentColor(from: line)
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
                            var eDelta = 0.0
                            if let e = value("E", in: words) {
                                if relativeE {
                                    eDelta = e
                                } else {
                                    eDelta = e - lastAbsE
                                    lastAbsE = e
                                }
                                cumulativeE += eDelta
                            }
                            if eDelta > 0 && (nx != x || ny != y) {
                                path.add(from: (x, y, z), to: (nx, ny, nz), byte: start, layer: Int(layer),
                                         width: extrusionWidth, height: layerHeight, feature: feature)
                            }
                            x = nx; y = ny; z = nz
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
        path.finish(layerCount: Int(layer))

        return GCodeFile(
            url: url,
            name: url.lastPathComponent,
            totalBytes: data.count,
            layerCount: Int(layer),
            layerHeights: layerZ,
            totalFilamentMM: commentFilamentMM ?? cumulativeE,
            totalFilamentG: commentFilamentG,
            estimatedTotalSeconds: estimate,
            filamentColorHex: commentColor,
            toolpath: path,
            lineStarts: lineStarts,
            lineLayer: lineLayer,
            lineFilamentMM: lineFilament,
            lineRemainingSec: lineRemaining
        )
    }

    /// Slicer defaults that say nothing about the real spool (PrusaSlicer's stock teal).
    static let stockFilamentColors: Set<String> = ["#29B2B2"]

    /// "; filament_colour = #00AE42" or "#00AE42;#FFFFFF" (several extruders: the first).
    static func filamentColor(from line: String) -> String? {
        guard let value = line.split(separator: "=", maxSplits: 1).last else { return nil }
        let first = value.split(whereSeparator: { $0 == ";" || $0 == "," }).first
            .map { $0.trimmingCharacters(in: .whitespaces).uppercased() } ?? ""
        guard first.hasPrefix("#"), first.count == 7,
              UInt32(first.dropFirst(), radix: 16) != nil,
              !stockFilamentColors.contains(first) else { return nil }
        return first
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

/// The extrusion moves of a G-code file, in file order, grouped by layer.
struct Toolpath {
    /// x0, y0, z0, x1, y1, z1 per segment, in printer coordinates (mm).
    private(set) var points: [Float] = []
    /// Byte offset of the line that makes each segment.
    private(set) var byteOffsets: [Int] = []
    /// Extrusion width and height (mm) and feature type of each segment.
    private(set) var widths: [Float] = []
    private(set) var heights: [Float] = []
    private(set) var features: [UInt8] = []
    /// Feature types that appear in this file.
    private(set) var featuresPresent = Set<UInt8>()
    /// layerStarts[L] is the first segment of layer L; layerStarts[layerCount + 1] is the end.
    private(set) var layerStarts: [Int] = []
    private(set) var minX = Float.greatestFiniteMagnitude, maxX = -Float.greatestFiniteMagnitude
    private(set) var minY = Float.greatestFiniteMagnitude, maxY = -Float.greatestFiniteMagnitude
    private(set) var maxZ: Float = 0
    // Bounds of everything, including the purge line before the first layer.
    private var allMinX = Float.greatestFiniteMagnitude, allMaxX = -Float.greatestFiniteMagnitude
    private var allMinY = Float.greatestFiniteMagnitude, allMaxY = -Float.greatestFiniteMagnitude

    var segmentCount: Int { byteOffsets.count }
    var isEmpty: Bool { byteOffsets.isEmpty }

    mutating func add(from a: (Double, Double, Double), to b: (Double, Double, Double), byte: Int, layer: Int,
                      width: Float, height: Float, feature: UInt8) {
        while layerStarts.count <= layer { layerStarts.append(byteOffsets.count) }
        points.append(contentsOf: [Float(a.0), Float(a.1), Float(a.2), Float(b.0), Float(b.1), Float(b.2)])
        byteOffsets.append(byte)
        widths.append(min(max(width, 0.1), 2))
        heights.append(min(max(height, 0.05), 1))
        features.append(feature)
        featuresPresent.insert(feature)
        allMinX = min(allMinX, Float(a.0), Float(b.0)); allMaxX = max(allMaxX, Float(a.0), Float(b.0))
        allMinY = min(allMinY, Float(a.1), Float(b.1)); allMaxY = max(allMaxY, Float(a.1), Float(b.1))
        guard layer >= 1 else { return } // min/max X/Y/Z frame the model, not the purge line
        minX = min(minX, Float(a.0), Float(b.0)); maxX = max(maxX, Float(a.0), Float(b.0))
        minY = min(minY, Float(a.1), Float(b.1)); maxY = max(maxY, Float(a.1), Float(b.1))
        maxZ = max(maxZ, Float(b.2))
    }

    mutating func finish(layerCount: Int) {
        while layerStarts.count <= layerCount + 1 { layerStarts.append(byteOffsets.count) }
        if isEmpty {
            minX = 0; maxX = 0; minY = 0; maxY = 0
        } else if minX > maxX {
            // No layer markers: frame everything.
            minX = allMinX; maxX = allMaxX; minY = allMinY; maxY = allMaxY
        }
    }

    func segments(inLayer layer: Int) -> Range<Int> {
        guard layer >= 0, layer + 1 < layerStarts.count else { return 0..<0 }
        return layerStarts[layer]..<layerStarts[layer + 1]
    }

    /// Number of segments whose line starts before `byte`, i.e. already sent to the nozzle.
    func printedSegments(atByte byte: Int) -> Int {
        var lo = 0, hi = byteOffsets.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if byteOffsets[mid] < byte { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// The layer that segment `index` belongs to.
    func layer(ofSegment index: Int) -> Int {
        var lo = 0, hi = max(layerStarts.count - 2, 0)
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if layerStarts[mid] <= index { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    func endPoint(ofSegment index: Int) -> (x: Float, y: Float, z: Float) {
        let p = index * 6
        return (points[p + 3], points[p + 4], points[p + 5])
    }
}

extension Toolpath {
    struct Feature {
        let name: String
        let color: (r: Float, g: Float, b: Float)
    }

    /// PrusaSlicer's ;TYPE: names, with colours close to its preview. Index 0 is "other".
    static let featureList: [Feature] = [
        // Orange outer walls, white inner walls, cool colours for everything inside, so
        // outlines stand out from infill on the dark background.
        Feature(name: "Other", color: (0.55, 0.57, 0.60)),
        Feature(name: "External perimeter", color: (1.00, 0.55, 0.12)),
        Feature(name: "Perimeter", color: (0.92, 0.92, 0.94)),
        Feature(name: "Overhang perimeter", color: (0.96, 0.27, 0.47)),
        Feature(name: "Internal infill", color: (0.18, 0.76, 0.86)),
        Feature(name: "Solid infill", color: (0.27, 0.46, 0.96)),
        Feature(name: "Top solid infill", color: (0.62, 0.86, 1.00)),
        Feature(name: "Ironing", color: (0.86, 0.68, 1.00)),
        Feature(name: "Bridge infill", color: (0.66, 0.42, 0.96)),
        Feature(name: "Gap fill", color: (0.60, 0.62, 0.66)),
        Feature(name: "Skirt/Brim", color: (0.45, 0.47, 0.52)),
        Feature(name: "Support material", color: (0.36, 0.86, 0.46)),
        Feature(name: "Support material interface", color: (0.20, 0.62, 0.36)),
        Feature(name: "Wipe tower", color: (0.62, 0.90, 0.62)),
    ]

    private static let featureIndex: [String: UInt8] = {
        var map: [String: UInt8] = [:]
        for (i, f) in featureList.enumerated() { map[f.name.lowercased()] = UInt8(i) }
        // Cura-style names
        map["wall-outer"] = 1; map["wall-inner"] = 2; map["fill"] = 4; map["skin"] = 5
        map["skirt"] = 10; map["support"] = 11; map["support-interface"] = 12
        return map
    }()

    static func feature(named name: String) -> UInt8 {
        featureIndex[name.trimmingCharacters(in: .whitespaces).lowercased()] ?? 0
    }
}


/// The last few parsed files, keyed by path, size and modification date.
final class GCodeCache: @unchecked Sendable {
    static let shared = GCodeCache()
    private let lock = NSLock()
    private var entries: [(key: String, file: GCodeFile)] = []
    private let limit = 3

    static func key(for url: URL) -> String? {
        guard let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = v.fileSize else { return nil }
        let mtime = v.contentModificationDate?.timeIntervalSince1970 ?? 0
        return "\(url.standardizedFileURL.path)|\(size)|\(mtime)"
    }

    func file(for key: String) -> GCodeFile? {
        lock.lock(); defer { lock.unlock() }
        guard let i = entries.firstIndex(where: { $0.key == key }) else { return nil }
        let entry = entries.remove(at: i)
        entries.append(entry)
        return entry.file
    }

    func store(_ file: GCodeFile, for key: String) {
        lock.lock(); defer { lock.unlock() }
        entries.removeAll { $0.key == key }
        entries.append((key, file))
        if entries.count > limit { entries.removeFirst(entries.count - limit) }
    }
}
