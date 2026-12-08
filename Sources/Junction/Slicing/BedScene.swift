import SwiftUI
import SceneKit
import simd

/// SceneKit scene for the Slice window: the Ender 3 V2 bed with the models on it.
/// Printer (x, y, z) maps to scene (x, z, -y), with the bed centre at the origin.
@MainActor
final class BedScene {
    let scene = SCNScene()
    let cameraNode = SCNNode()
    let target = SCNVector3(0, 20, 0)
    private let models = SCNNode()
    private var builtRevision = -1
    private var nodes: [UUID: SCNNode] = [:]

    init() {
        let camera = SCNCamera()
        camera.zNear = 1
        camera.zFar = 5000
        camera.fieldOfView = 38
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 380
        scene.rootNode.addChildNode(ambient)
        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 700
        key.eulerAngles = SCNVector3(-0.4, 0.3, 0)
        cameraNode.addChildNode(key)
        let top = SCNNode()
        top.light = SCNLight()
        top.light?.type = .directional
        top.light?.intensity = 300
        top.eulerAngles = SCNVector3(-CGFloat.pi / 2, 0, 0)
        scene.rootNode.addChildNode(top)

        scene.rootNode.addChildNode(Self.bed())
        scene.rootNode.addChildNode(models)
        resetCamera()
    }

    func resetCamera() {
        cameraNode.position = SCNVector3(0, 230, 300)
        cameraNode.look(at: target)
    }

    /// Rebuilds the model nodes when the session's models change.
    func update(_ session: SliceSession, color: NSColor) {
        let layout = session.layout
        if builtRevision != session.revision {
            builtRevision = session.revision
            let ids = Set(session.models.map(\.id))
            for (id, node) in nodes where !ids.contains(id) {
                node.removeFromParentNode()
                nodes[id] = nil
            }
            for m in session.models {
                nodes[m.id]?.removeFromParentNode()
                let node = SCNNode(geometry: Self.geometry(m.placed))
                models.addChildNode(node)
                nodes[m.id] = node
            }
        }
        for m in session.models {
            guard let node = nodes[m.id] else { continue }
            let p = layout[m.id] ?? .zero
            node.position = SCNVector3(CGFloat(p.x), 0, CGFloat(-p.y))
            let selected = m.id == session.selected?.id && session.models.count > 1
            let fits = session.fits(m)
            let c: NSColor = fits ? (selected ? color.blended(withFraction: 0.25, of: .white) ?? color : color) : .systemRed
            node.geometry?.firstMaterial?.diffuse.contents = c
        }
    }

    // MARK: - Geometry

    static func geometry(_ mesh: Mesh) -> SCNGeometry {
        let count = mesh.vertices.count
        var positions = [Float](repeating: 0, count: count * 3)
        var normals = [Float](repeating: 0, count: count * 3)
        for t in 0..<(count / 3) {
            let a = mesh.vertices[t * 3], b = mesh.vertices[t * 3 + 1], c = mesh.vertices[t * 3 + 2]
            var n = simd_cross(b - a, c - a)
            let len = simd_length(n)
            n = len > 0 ? n / len : SIMD3(0, 0, 1)
            for (k, v) in [a, b, c].enumerated() {
                let i = (t * 3 + k) * 3
                positions[i] = v.x; positions[i + 1] = v.z; positions[i + 2] = -v.y
                normals[i] = n.x; normals[i + 1] = n.z; normals[i + 2] = -n.y
            }
        }
        func source(_ values: [Float], _ semantic: SCNGeometrySource.Semantic) -> SCNGeometrySource {
            SCNGeometrySource(data: values.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: semantic,
                              vectorCount: count, usesFloatComponents: true, componentsPerVector: 3,
                              bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                              dataStride: MemoryLayout<Float>.size * 3)
        }
        let indices = (0..<UInt32(count)).map { $0 }
        let element = SCNGeometryElement(data: indices.withUnsafeBufferPointer { Data(buffer: $0) },
                                         primitiveType: .triangles, primitiveCount: count / 3,
                                         bytesPerIndex: MemoryLayout<UInt32>.size)
        let geometry = SCNGeometry(sources: [source(positions, .vertex), source(normals, .normal)], elements: [element])
        let material = SCNMaterial()
        material.lightingModel = .blinn
        material.specular.contents = NSColor(white: 0.25, alpha: 1)
        material.diffuse.contents = NSColor.systemGreen
        geometry.materials = [material]
        return geometry
    }

    /// The 210 × 220 mm printable area with a 10 mm grid.
    private static func bed() -> SCNNode {
        let node = SCNNode()
        let w = CGFloat(SliceSession.bedSize.x), d = CGFloat(SliceSession.bedSize.y)
        let plate = SCNBox(width: w, height: 2, length: d, chamferRadius: 1)
        let m = SCNMaterial()
        m.diffuse.contents = NSColor(white: 0.17, alpha: 1)
        m.lightingModel = .lambert
        plate.materials = [m]
        let plateNode = SCNNode(geometry: plate)
        plateNode.position = SCNVector3(0, -1.05, 0)
        node.addChildNode(plateNode)

        var points: [SCNVector3] = []
        var x = -w / 2
        while x <= w / 2 + 0.01 {
            points += [SCNVector3(x, 0.05, -d / 2), SCNVector3(x, 0.05, d / 2)]
            x += 10
        }
        var z = -d / 2
        while z <= d / 2 + 0.01 {
            points += [SCNVector3(-w / 2, 0.05, z), SCNVector3(w / 2, 0.05, z)]
            z += 10
        }
        let src = SCNGeometrySource(vertices: points)
        let idx = (0..<Int32(points.count)).map { $0 }
        let el = SCNGeometryElement(indices: idx, primitiveType: .line)
        let grid = SCNGeometry(sources: [src], elements: [el])
        let gm = SCNMaterial()
        gm.lightingModel = .constant
        gm.diffuse.contents = NSColor(white: 0.32, alpha: 1)
        grid.materials = [gm]
        node.addChildNode(SCNNode(geometry: grid))
        return node
    }
}

struct BedView: NSViewRepresentable {
    let controller: BedScene
    let session: SliceSession
    let revision: Int
    let selection: UUID?
    let color: NSColor

    func makeNSView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = controller.scene
        view.pointOfView = controller.cameraNode
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.inertiaEnabled = true
        view.defaultCameraController.target = controller.target
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = .clear
        controller.update(session, color: color)
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        controller.update(session, color: color)
    }
}
