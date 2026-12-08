import Foundation
import simd

/// A triangle mesh in millimetres, loaded from STL, OBJ or 3MF.
struct Mesh {
    /// Three vertices per triangle.
    var vertices: [SIMD3<Float>] = []

    static let extensions: Set<String> = ["stl", "obj", "3mf"]

    var triangleCount: Int { vertices.count / 3 }

    var bounds: (min: SIMD3<Float>, max: SIMD3<Float>) {
        guard let first = vertices.first else { return (.zero, .zero) }
        var lo = first, hi = first
        for v in vertices {
            lo = simd_min(lo, v)
            hi = simd_max(hi, v)
        }
        return (lo, hi)
    }

    var size: SIMD3<Float> { let b = bounds; return b.max - b.min }

    /// Rotated by whole quarter turns, scaled, then moved so it sits on the bed centred on (0, 0).
    func transformed(rotation: SIMD3<Int>, scale: Float) -> Mesh {
        var m = matrix_identity_float3x3
        func rot(_ axis: SIMD3<Float>, _ quarterTurns: Int) -> simd_float3x3 {
            simd_float3x3(simd_quatf(angle: Float(quarterTurns) * .pi / 2, axis: axis))
        }
        m = rot([0, 0, 1], rotation.z) * rot([0, 1, 0], rotation.y) * rot([1, 0, 0], rotation.x) * m
        var out = Mesh(vertices: vertices.map { m * $0 * scale })
        let b = out.bounds
        let offset = SIMD3<Float>((b.min.x + b.max.x) / 2, (b.min.y + b.max.y) / 2, b.min.z)
        for i in out.vertices.indices { out.vertices[i] -= offset }
        return out
    }

    // MARK: - Loading

    static func load(url: URL) throws -> Mesh {
        let mesh: Mesh
        switch url.pathExtension.lowercased() {
        case "stl": mesh = try loadSTL(Data(contentsOf: url, options: .mappedIfSafe))
        case "obj": mesh = try loadOBJ(String(contentsOf: url, encoding: .utf8))
        case "3mf": mesh = try load3MF(url)
        default: throw SlicerError(message: "Junction can open STL, OBJ and 3MF models.")
        }
        guard mesh.triangleCount > 0 else { throw SlicerError(message: "\(url.lastPathComponent) has no triangles.") }
        return mesh
    }

    static func loadSTL(_ data: Data) throws -> Mesh {
        // Binary: 80-byte header, UInt32 count, 50 bytes per triangle.
        if data.count >= 84 {
            let count = data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 80, as: UInt32.self).littleEndian) }
            if data.count == 84 + count * 50 {
                var mesh = Mesh()
                mesh.vertices.reserveCapacity(count * 3)
                data.withUnsafeBytes { raw in
                    for t in 0..<count {
                        let base = 84 + t * 50 + 12
                        for v in 0..<3 {
                            let o = base + v * 12
                            func f(_ k: Int) -> Float {
                                Float(bitPattern: raw.loadUnaligned(fromByteOffset: o + k * 4, as: UInt32.self).littleEndian)
                            }
                            mesh.vertices.append(SIMD3(f(0), f(1), f(2)))
                        }
                    }
                }
                return mesh
            }
        }
        // ASCII: "vertex x y z" lines.
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw SlicerError(message: "This STL file couldn't be read.")
        }
        var mesh = Mesh()
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count == 4, parts[0] == "vertex",
                  let x = Float(parts[1]), let y = Float(parts[2]), let z = Float(parts[3]) else { continue }
            mesh.vertices.append(SIMD3(x, y, z))
        }
        mesh.vertices.removeLast(mesh.vertices.count % 3)
        return mesh
    }

    static func loadOBJ(_ text: String) throws -> Mesh {
        var positions: [SIMD3<Float>] = []
        var mesh = Mesh()
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard let head = parts.first else { continue }
            if head == "v", parts.count >= 4, let x = Float(parts[1]), let y = Float(parts[2]), let z = Float(parts[3]) {
                positions.append(SIMD3(x, y, z))
            } else if head == "f", parts.count >= 4 {
                let idx: [Int] = parts.dropFirst().compactMap { token in
                    guard let i = Int(token.split(separator: "/").first ?? "") else { return nil }
                    return i < 0 ? positions.count + i : i - 1
                }
                guard idx.count >= 3, idx.allSatisfy({ positions.indices.contains($0) }) else { continue }
                for k in 1..<(idx.count - 1) {   // fan-triangulate polygons
                    mesh.vertices += [positions[idx[0]], positions[idx[k]], positions[idx[k + 1]]]
                }
            }
        }
        return mesh
    }

    /// 3MF is a zip; the mesh is in `3D/3dmodel.model`. Build items' transforms are applied.
    static func load3MF(_ url: URL) throws -> Mesh {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", url.path, "3D/3dmodel.model"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, !data.isEmpty else {
            throw SlicerError(message: "This 3MF file couldn't be opened.")
        }
        let reader = ThreeMFReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse() else { throw SlicerError(message: "This 3MF file couldn't be read.") }
        return reader.mesh()
    }

    // MARK: - Writing

    func writeBinarySTL(to url: URL) throws {
        var data = Data(count: 80)
        var count = UInt32(triangleCount).littleEndian
        data.append(Data(bytes: &count, count: 4))
        data.reserveCapacity(84 + triangleCount * 50)
        func append(_ v: SIMD3<Float>) {
            for c in [v.x, v.y, v.z] {
                var bits = c.bitPattern.littleEndian
                data.append(Data(bytes: &bits, count: 4))
            }
        }
        for t in 0..<triangleCount {
            let a = vertices[t * 3], b = vertices[t * 3 + 1], c = vertices[t * 3 + 2]
            let n = simd_normalize(simd_cross(b - a, c - a))
            append(n.x.isNaN ? .zero : n)
            append(a); append(b); append(c)
            data.append(contentsOf: [0, 0])
        }
        try data.write(to: url, options: .atomic)
    }

    /// A cube standing on z = 0, for the slicer test.
    static func cube(size s: Float) -> Mesh {
        let h = s / 2
        let p: [SIMD3<Float>] = [[-h, -h, 0], [h, -h, 0], [h, h, 0], [-h, h, 0],
                                 [-h, -h, s], [h, -h, s], [h, h, s], [-h, h, s]]
        let faces = [[0, 2, 1], [0, 3, 2], [4, 5, 6], [4, 6, 7], [0, 1, 5], [0, 5, 4],
                     [1, 2, 6], [1, 6, 5], [2, 3, 7], [2, 7, 6], [3, 0, 4], [3, 4, 7]]
        return Mesh(vertices: faces.flatMap { $0.map { p[$0] } })
    }
}

/// Collects objects' meshes and build items from a 3MF model file.
private final class ThreeMFReader: NSObject, XMLParserDelegate {
    private var objects: [String: Mesh] = [:]
    private var components: [String: [(id: String, transform: simd_float4x4)]] = [:]
    private var items: [(id: String, transform: simd_float4x4)] = []
    private var currentID: String?
    private var positions: [SIMD3<Float>] = []
    private var current = Mesh()

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes a: [String: String] = [:]) {
        switch name.split(separator: ":").last.map(String.init) ?? name {
        case "object":
            currentID = a["id"]; positions = []; current = Mesh()
        case "vertex":
            positions.append(SIMD3(Float(a["x"] ?? "") ?? 0, Float(a["y"] ?? "") ?? 0, Float(a["z"] ?? "") ?? 0))
        case "triangle":
            if let i = Int(a["v1"] ?? ""), let j = Int(a["v2"] ?? ""), let k = Int(a["v3"] ?? ""),
               positions.indices.contains(i), positions.indices.contains(j), positions.indices.contains(k) {
                current.vertices += [positions[i], positions[j], positions[k]]
            }
        case "component":
            if let id = currentID, let ref = a["objectid"] {
                components[id, default: []].append((ref, Self.transform(a["transform"])))
            }
        case "item":
            if let ref = a["objectid"] { items.append((ref, Self.transform(a["transform"]))) }
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if (name.split(separator: ":").last.map(String.init) ?? name) == "object", let id = currentID {
            objects[id] = current
            currentID = nil
        }
    }

    func mesh() -> Mesh {
        var out = Mesh()
        let list = items.isEmpty ? objects.keys.sorted().map { ($0, matrix_identity_float4x4) } : items
        for (id, t) in list { append(id, t, into: &out, depth: 0) }
        return out
    }

    private func append(_ id: String, _ t: simd_float4x4, into out: inout Mesh, depth: Int) {
        guard depth < 8 else { return }
        if let mesh = objects[id] {
            out.vertices += mesh.vertices.map { v in
                let p = t * SIMD4(v, 1)
                return SIMD3(p.x, p.y, p.z)
            }
        }
        for c in components[id] ?? [] { append(c.id, t * c.transform, into: &out, depth: depth + 1) }
    }

    /// 3MF transforms are 12 numbers: a 3×3 matrix by rows-of-columns, then the translation.
    static func transform(_ text: String?) -> simd_float4x4 {
        guard let text else { return matrix_identity_float4x4 }
        let n = text.split(separator: " ").compactMap { Float($0) }
        guard n.count == 12 else { return matrix_identity_float4x4 }
        return simd_float4x4(columns: (SIMD4(n[0], n[1], n[2], 0), SIMD4(n[3], n[4], n[5], 0),
                                       SIMD4(n[6], n[7], n[8], 0), SIMD4(n[9], n[10], n[11], 1)))
    }
}
