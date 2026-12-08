import SwiftUI
import SceneKit
import AppKit

/// SceneKit scene for a G-code toolpath: printed layers solid, remaining layers faint,
/// the current layer split where the nozzle is, and a marker at the nozzle.
@MainActor
final class ToolpathScene {
    let scene = SCNScene()
    let cameraNode = SCNNode()
    private(set) var target = SCNVector3Zero
    private(set) var loadedID: UUID?

    private let content = SCNNode()
    private var layerNodes: [SCNNode] = []
    private let splitPrinted = SCNNode()
    private let splitRemaining = SCNNode()
    private let nozzle: SCNNode
    private var toolpath = Toolpath()
    private var center: (x: Float, y: Float) = (110, 110)
    private var lastState: State?

    private struct State: Equatable {
        var printed: Int?
        var maxLayer: Int
        var hideRemaining: Bool
    }

    private let printedMaterial = ToolpathScene.material(.systemOrange, alpha: 1)
    /// Printed colour per layer: darker at the bottom, alternating slightly so layers read as 3D.
    private var layerMaterials: [SCNMaterial] = []
    private let remainingMaterial = ToolpathScene.material(.secondaryLabelColor, alpha: 0.18)

    init() {
        let camera = SCNCamera()
        camera.zNear = 1
        camera.zFar = 5000
        camera.fieldOfView = 40
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)
        scene.rootNode.addChildNode(content)

        let sphere = SCNSphere(radius: 1.6)
        sphere.firstMaterial = ToolpathScene.material(.systemRed, alpha: 1)
        nozzle = SCNNode(geometry: sphere)
        nozzle.isHidden = true
        scene.rootNode.addChildNode(nozzle)
        scene.rootNode.addChildNode(splitPrinted)
        scene.rootNode.addChildNode(splitRemaining)
        resetCamera()
    }

    // MARK: - Loading

    func load(_ path: Toolpath, layerCount: Int, id: UUID) {
        guard id != loadedID else { return }
        loadedID = id
        toolpath = path
        lastState = nil
        content.childNodes.forEach { $0.removeFromParentNode() }
        layerNodes = []
        center = ((path.minX + path.maxX) / 2, (path.minY + path.maxY) / 2)

        content.addChildNode(bedNode())
        let count = max(layerCount, 0)
        layerMaterials = (0...count).map { layer in
            let t = count > 0 ? CGFloat(layer) / CGFloat(count) : 1
            let brightness = 0.55 + 0.4 * t + (layer % 2 == 0 ? 0.05 : -0.05)
            let color = NSColor(hue: 0.075, saturation: 0.85, brightness: min(brightness, 1), alpha: 1)
            return ToolpathScene.material(color, alpha: 1)
        }
        for layer in 0...count {
            let node = SCNNode()
            node.geometry = geometry(for: path.segments(inLayer: layer))
            node.geometry?.materials = [layerMaterials[layer]]
            content.addChildNode(node)
            layerNodes.append(node)
        }
        resetCamera()
    }

    func resetCamera() {
        let spanX = CGFloat(toolpath.maxX - toolpath.minX)
        let spanY = CGFloat(toolpath.maxY - toolpath.minY)
        let height = CGFloat(toolpath.maxZ)
        let span = max(spanX, spanY, height, 40)
        target = SCNVector3(0, height / 2, 0)
        cameraNode.position = SCNVector3(0, height / 2 + span * 0.9, span * 1.6)
        cameraNode.look(at: target)
    }

    // MARK: - Progress

    /// `byte`: the printer's position in the file, or nil to show the whole file as a preview.
    func update(byte: Int?, maxLayer: Int, hideRemaining: Bool) {
        let printed = byte.map { toolpath.printedSegments(atByte: $0) }
        let state = State(printed: printed, maxLayer: maxLayer, hideRemaining: hideRemaining)
        guard state != lastState else { return }
        let printedChanged = state.printed != lastState?.printed
        lastState = state

        let currentLayer = printed.map { toolpath.layer(ofSegment: max($0 - 1, 0)) }
        for (layer, node) in layerNodes.enumerated() {
            guard layer <= maxLayer else { node.isHidden = true; continue }
            guard let currentLayer else {
                node.isHidden = false
                node.geometry?.materials = [layerMaterials[layer]]
                continue
            }
            if layer < currentLayer {
                node.isHidden = false
                node.geometry?.materials = [layerMaterials[layer]]
            } else if layer > currentLayer {
                node.isHidden = hideRemaining
                node.geometry?.materials = [remainingMaterial]
            } else {
                node.isHidden = true // drawn by the split nodes
            }
        }

        if let printed, let currentLayer, currentLayer <= maxLayer {
            if printedChanged || splitPrinted.geometry == nil {
                let range = toolpath.segments(inLayer: currentLayer)
                let cut = min(max(printed, range.lowerBound), range.upperBound)
                splitPrinted.geometry = geometry(for: range.lowerBound..<cut)
                splitPrinted.geometry?.materials = [layerMaterials.indices.contains(currentLayer) ? layerMaterials[currentLayer] : printedMaterial]
                splitRemaining.geometry = geometry(for: cut..<range.upperBound)
                splitRemaining.geometry?.materials = [remainingMaterial]
            }
            splitPrinted.isHidden = false
            splitRemaining.isHidden = hideRemaining
            if printed > 0 {
                let p = toolpath.endPoint(ofSegment: printed - 1)
                nozzle.position = scenePoint(p.x, p.y, p.z)
                nozzle.isHidden = false
            } else {
                nozzle.isHidden = true
            }
        } else {
            splitPrinted.isHidden = true
            splitRemaining.isHidden = true
            nozzle.isHidden = true
            if printed == nil {
                splitPrinted.geometry = nil
                splitRemaining.geometry = nil
            }
        }
    }

    // MARK: - Geometry

    /// Printer (x, y, z) → scene: x right, z up becomes y up, y back becomes -z.
    private func scenePoint(_ x: Float, _ y: Float, _ z: Float) -> SCNVector3 {
        SCNVector3(CGFloat(x - center.x), CGFloat(z), CGFloat(-(y - center.y)))
    }

    private func geometry(for range: Range<Int>) -> SCNGeometry? {
        guard !range.isEmpty else { return nil }
        let pts = toolpath.points
        var floats = [Float]()
        floats.reserveCapacity(range.count * 6)
        for i in range {
            let p = i * 6
            floats.append(contentsOf: [pts[p] - center.x, pts[p + 2], -(pts[p + 1] - center.y),
                                       pts[p + 3] - center.x, pts[p + 5], -(pts[p + 4] - center.y)])
        }
        let data = floats.withUnsafeBufferPointer { Data(buffer: $0) }
        let vertexCount = range.count * 2
        let source = SCNGeometrySource(data: data, semantic: .vertex, vectorCount: vertexCount,
                                       usesFloatComponents: true, componentsPerVector: 3,
                                       bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                                       dataStride: MemoryLayout<Float>.size * 3)
        let indices = (0..<Int32(vertexCount)).map { $0 }
        let element = SCNGeometryElement(indices: indices, primitiveType: .line)
        return SCNGeometry(sources: [source], elements: [element])
    }

    /// The Ender 3 V2's 220 × 220 mm bed.
    private func bedNode() -> SCNNode {
        let plane = SCNPlane(width: 220, height: 220)
        let mat = ToolpathScene.material(.tertiaryLabelColor, alpha: 0.25)
        mat.isDoubleSided = true
        plane.materials = [mat]
        let node = SCNNode(geometry: plane)
        node.eulerAngles = SCNVector3(-CGFloat.pi / 2, 0, 0)
        node.position = scenePoint(110, 110, -0.05)
        return node
    }

    private static func material(_ color: NSColor, alpha: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = color.withAlphaComponent(alpha)
        if alpha < 1 {
            m.transparency = alpha
            m.writesToDepthBuffer = false
            m.blendMode = .alpha
        }
        return m
    }
}

struct ToolpathView: NSViewRepresentable {
    let controller: ToolpathScene
    let fileID: UUID?

    final class Coordinator {
        var appliedID: UUID?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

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
        context.coordinator.appliedID = fileID
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        guard context.coordinator.appliedID != fileID else { return }
        context.coordinator.appliedID = fileID
        view.pointOfView = controller.cameraNode
        view.defaultCameraController.target = controller.target
    }
}

/// The 3D print view card: orbit and zoom with the mouse or trackpad.
struct PrintPreviewCard: View {
    @Environment(PrinterModel.self) private var printer
    @State private var controller = ToolpathScene()
    @State private var maxLayer: Double = 0
    @State private var hideRemaining = false
    @State private var resetCount = 0

    var body: some View {
        GroupBox {
            if let file = printer.file, !file.toolpath.isEmpty {
                VStack(spacing: 10) {
                    ToolpathView(controller: controller, fileID: file.id)
                        .id(resetCount)
                        .frame(minHeight: 380)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    HStack(spacing: 12) {
                        Text("Layers").font(.caption).foregroundStyle(.secondary)
                        Slider(value: $maxLayer, in: 0...Double(max(file.layerCount, 1)))
                        Text("\(Int(maxLayer.rounded())) / \(file.layerCount)")
                            .monospacedDigit().font(.callout)
                            .frame(width: 80, alignment: .trailing)
                        Toggle("Hide remaining", isOn: $hideRemaining)
                            .toggleStyle(.checkbox)
                        Button {
                            controller.resetCamera()
                            resetCount += 1
                        } label: { Image(systemName: "scope") }
                            .help("Reset the view")
                    }
                }
                .padding(4)
                .onAppear { load(file) }
                .onChange(of: file.id) { load(file) }
                .onChange(of: printer.sdByte) { refresh() }
                .onChange(of: printer.fileMatchesPrint) { refresh() }
                .onChange(of: maxLayer) { refresh() }
                .onChange(of: hideRemaining) { refresh() }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "cube.transparent").font(.largeTitle)
                    Text(printer.file == nil ? "Load a .gcode file to see it in 3D" : "No extrusion moves found in this file")
                        .font(.callout)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 180)
            }
        } label: { Label("Print view", systemImage: "cube.transparent") }
    }

    private func load(_ file: GCodeFile) {
        let isNew = controller.loadedID != file.id
        controller.load(file.toolpath, layerCount: file.layerCount, id: file.id)
        if isNew { maxLayer = Double(file.layerCount) }
        refresh()
    }

    private func refresh() {
        controller.update(byte: printer.fileMatchesPrint ? printer.sdByte : nil,
                          maxLayer: Int(maxLayer.rounded()),
                          hideRemaining: hideRemaining)
    }
}
