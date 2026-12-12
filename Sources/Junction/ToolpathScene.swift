import SwiftUI
import SceneKit
import AppKit

/// Colour schemes for the print view.
enum PrintViewColors: String, CaseIterable, Identifiable {
    /// Everything in the filament colour, shaded by height; the current layer stands out
    /// in a contrasting colour.
    case filament = "Filament"
    /// Each line coloured by what it is (walls, infill, support…).
    case lineType = "Line type"

    var id: String { rawValue }

    /// Bambu Lab green, #00AE42.
    static let defaultFilamentHex = "#00AE42"

    /// The colour to draw a file in: the slicer's filament colour when the file has one and
    /// following it is on, otherwise the colour picked by hand (green #00AE42 by default).
    static func filamentRGB(for file: GCodeFile?, manualHex: String, followGCode: Bool) -> RGB {
        if followGCode, let hex = file?.filamentColorHex, let rgb = ColorMath.rgb(hex: hex) { return rgb }
        return ColorMath.rgb(hex: manualHex) ?? (0, 0.68, 0.26)
    }
}

typealias RGB = (r: Float, g: Float, b: Float)

enum ColorMath {
    static func rgb(hex: String) -> RGB? {
        var h = hex.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        return (Float((v >> 16) & 0xFF) / 255, Float((v >> 8) & 0xFF) / 255, Float(v & 0xFF) / 255)
    }

    static func hex(_ c: RGB) -> String {
        func byte(_ x: Float) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(c.r), byte(c.g), byte(c.b))
    }

    /// A colour that stands out against `c`: its opposite hue, bright and saturated;
    /// orange for greys, whites and blacks.
    static func highlight(for c: RGB) -> RGB {
        let ns = NSColor(srgbRed: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: 1)
        guard ns.saturationComponent > 0.2 else { return (1.00, 0.55, 0.12) }
        let hue = (ns.hueComponent + 0.5).truncatingRemainder(dividingBy: 1)
        let out = NSColor(hue: hue, saturation: 0.75, brightness: 1, alpha: 1).usingColorSpace(.sRGB) ?? ns
        return (Float(out.redComponent), Float(out.greenComponent), Float(out.blueComponent))
    }
}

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

    /// Lit and coloured per vertex by feature type.
    private let printedMaterial = ToolpathScene.material(.white, alpha: 1, lit: true)
    private let remainingMaterial = ToolpathScene.material(.white, alpha: 0.12, lit: true)

    init() {
        let camera = SCNCamera()
        camera.zNear = 1
        camera.zFar = 5000
        camera.fieldOfView = 40
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)

        // Soft ambient fill plus a key light that follows the camera, and one from above.
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 350
        scene.rootNode.addChildNode(ambient)
        let headlight = SCNNode()
        headlight.light = SCNLight()
        headlight.light?.type = .directional
        headlight.light?.intensity = 650
        headlight.eulerAngles = SCNVector3(-0.35, 0.25, 0)
        cameraNode.addChildNode(headlight)
        let top = SCNNode()
        top.light = SCNLight()
        top.light?.type = .directional
        top.light?.intensity = 350
        top.eulerAngles = SCNVector3(-CGFloat.pi / 2, 0, 0)
        scene.rootNode.addChildNode(top)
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

    private(set) var colors: PrintViewColors = .filament
    private var filament: RGB = (0, 0.68, 0.26)
    private var highlight: RGB = (1, 0.4, 0.7)

    func load(_ path: Toolpath, layerCount: Int, id: UUID, colors: PrintViewColors, filament: RGB) {
        guard id != loadedID || colors != self.colors || filament != self.filament else { return }
        let sameFile = id == loadedID
        loadedID = id
        self.colors = colors
        self.filament = filament
        self.highlight = ColorMath.highlight(for: filament)
        toolpath = path
        lastState = nil
        content.childNodes.forEach { $0.removeFromParentNode() }
        layerNodes = []
        center = ((path.minX + path.maxX) / 2, (path.minY + path.maxY) / 2)

        content.addChildNode(bedNode())
        for layer in 0...max(layerCount, 0) {
            let node = SCNNode()
            node.geometry = geometry(for: path.segments(inLayer: layer))
            node.geometry?.materials = [printedMaterial]
            content.addChildNode(node)
            layerNodes.append(node)
        }
        splitPrinted.geometry = nil
        splitRemaining.geometry = nil
        if !sameFile { resetCamera() }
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
                node.geometry?.materials = [printedMaterial]
                continue
            }
            if layer < currentLayer {
                node.isHidden = false
                node.geometry?.materials = [printedMaterial]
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
                splitPrinted.geometry = geometry(for: range.lowerBound..<cut,
                                                 highlight: colors == .filament ? highlight : nil)
                splitPrinted.geometry?.materials = [printedMaterial]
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

    /// Each extrusion move becomes a bead: a diamond cross-section (top, right, bottom, left)
    /// swept from start to end, sized by the slicer's line width and layer height, with
    /// normals that make it shade like a rounded line. Coloured by feature type.
    private func geometry(for range: Range<Int>, highlight: (r: Float, g: Float, b: Float)? = nil) -> SCNGeometry? {
        guard !range.isEmpty else { return nil }
        let pts = toolpath.points
        let n = range.count
        var positions = [Float](); positions.reserveCapacity(n * 24)
        var normals = [Float](); normals.reserveCapacity(n * 24)
        var colors = [Float](); colors.reserveCapacity(n * 24)
        var indices = [UInt32](); indices.reserveCapacity(n * 24)
        let cx = center.x, cy = center.y

        var k: UInt32 = 0
        for i in range {
            let p = i * 6
            let ax = pts[p], ay = pts[p + 1], az = pts[p + 2]
            let bx = pts[p + 3], by = pts[p + 4], bz = pts[p + 5]
            let dx = bx - ax, dy = by - ay
            let len = (dx * dx + dy * dy).squareRoot()
            guard len > 0 else { continue }
            let sx = -dy / len, sy = dx / len           // sideways, in the XY plane
            let hw = toolpath.widths[i] / 2, hh = toolpath.heights[i] / 2
            let c = highlight ?? color(ofSegment: i, z: az)

            // Two rings of four vertices (top, right, bottom, left), appended directly:
            // no temporary arrays, which made big files slow to draw.
            @inline(__always) func vertex(_ x: Float, _ y: Float, _ z: Float, _ nx: Float, _ ny: Float, _ nz: Float) {
                // Printer → scene: x right, z up, y back.
                positions.append(x - cx); positions.append(z); positions.append(-(y - cy))
                normals.append(nx); normals.append(nz); normals.append(-ny)
                colors.append(c.r); colors.append(c.g); colors.append(c.b)
            }
            @inline(__always) func ring(_ ex: Float, _ ey: Float, _ ez: Float) {
                let mz = ez - hh                        // the nozzle sits on top of the bead
                vertex(ex, ey, mz + hh, 0, 0, 1)
                vertex(ex + sx * hw, ey + sy * hw, mz, sx, sy, 0)
                vertex(ex, ey, mz - hh, 0, 0, -1)
                vertex(ex - sx * hw, ey - sy * hw, mz, -sx, -sy, 0)
            }
            ring(ax, ay, az)
            ring(bx, by, bz)
            for j: UInt32 in 0..<4 {
                let j2 = (j + 1) % 4
                let a0 = k + j, a1 = k + j2, b0 = k + 4 + j, b1 = k + 4 + j2
                indices.append(a0); indices.append(b0); indices.append(b1)
                indices.append(a0); indices.append(b1); indices.append(a1)
            }
            k += 8
        }
        guard k > 0 else { return nil }

        func source(_ values: [Float], _ semantic: SCNGeometrySource.Semantic) -> SCNGeometrySource {
            let data = values.withUnsafeBufferPointer { Data(buffer: $0) }
            return SCNGeometrySource(data: data, semantic: semantic, vectorCount: Int(k),
                                     usesFloatComponents: true, componentsPerVector: 3,
                                     bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                                     dataStride: MemoryLayout<Float>.size * 3)
        }
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        return SCNGeometry(sources: [source(positions, .vertex), source(normals, .normal), source(colors, .color)],
                           elements: [element])
    }

    private func color(ofSegment i: Int, z: Float) -> (r: Float, g: Float, b: Float) {
        switch colors {
        case .lineType:
            let f = Int(toolpath.features[i])
            return Toolpath.featureList[f < Toolpath.featureList.count ? f : 0].color
        case .filament:
            // Darker at the bottom, brighter at the top, so the shape reads in 3D.
            let t = toolpath.maxZ > 0 ? min(max(z / toolpath.maxZ, 0), 1) : 1
            let k = 0.6 + 0.4 * t
            return (filament.r * k, filament.g * k, filament.b * k)
        }
    }

    /// The Ender 3 V2's 220 × 220 mm bed.
    private func bedNode() -> SCNNode {
        let plane = SCNPlane(width: 220, height: 220)
        let mat = ToolpathScene.material(NSColor(white: 0.45, alpha: 1), alpha: 0.35)
        mat.isDoubleSided = true
        plane.materials = [mat]
        let node = SCNNode(geometry: plane)
        node.eulerAngles = SCNVector3(-CGFloat.pi / 2, 0, 0)
        node.position = scenePoint(110, 110, -0.05)
        return node
    }

    private static func material(_ color: NSColor, alpha: CGFloat, lit: Bool = false) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = lit ? .lambert : .constant
        m.isDoubleSided = lit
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
    @AppStorage("printViewColors") private var colors: PrintViewColors = .filament
    @AppStorage("filamentColor") private var filamentHex = PrintViewColors.defaultFilamentHex
    @AppStorage("filamentFromGCode") private var followGCode = false

    /// The G-code's own colour when it has one and that's switched on, else the picker's.
    private var usesGCodeColor: Bool { followGCode && printer.file?.filamentColorHex != nil }
    private var filamentRGB: RGB {
        PrintViewColors.filamentRGB(for: printer.file, manualHex: filamentHex, followGCode: followGCode)
    }

    private var filamentColor: Binding<Color> {
        Binding(
            get: { let c = filamentRGB; return Color(.sRGB, red: Double(c.r), green: Double(c.g), blue: Double(c.b)) },
            set: { newValue in
                if let ns = NSColor(newValue).usingColorSpace(.sRGB) {
                    filamentHex = ColorMath.hex((Float(ns.redComponent), Float(ns.greenComponent), Float(ns.blueComponent)))
                }
            })
    }

    var body: some View {
        GroupBox {
            if let file = printer.file, !file.toolpath.isEmpty {
                VStack(spacing: 10) {
                    ToolpathView(controller: controller, fileID: file.id)
                        .id(resetCount)
                        .frame(minHeight: 380)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    HStack(alignment: .top) {
                        if colors == .lineType {
                            FeatureLegend(features: file.toolpath.featuresPresent)
                        } else {
                            FilamentLegend(filament: filamentRGB)
                            if file.filamentColorHex != nil {
                                Toggle("From G-code", isOn: $followGCode)
                                    .toggleStyle(.checkbox)
                                    .font(.caption)
                                    .help("Use the filament colour the slicer wrote into this file (\(file.filamentColorHex ?? ""))")
                            }
                            ColorPicker("Filament colour", selection: filamentColor, supportsOpacity: false)
                                .font(.caption)
                                .fixedSize()
                                .disabled(usesGCodeColor)
                            Button("Reset") { filamentHex = PrintViewColors.defaultFilamentHex }
                                .controlSize(.small)
                                .disabled(usesGCodeColor)
                                .help("Back to the default green")
                        }
                        Picker("Colours", selection: $colors) {
                            ForEach(PrintViewColors.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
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
                .onChange(of: colors) { load(file) }
                .onChange(of: filamentHex) { load(file) }
                .onChange(of: followGCode) { load(file) }
            } else {
                VStack(spacing: 6) {
                    if printer.loadingFileName != nil {
                        ProgressView().controlSize(.large)
                    } else {
                        Image(systemName: "cube.transparent").font(.largeTitle)
                    }
                    Text(printer.loadingFileName.map { "Reading \($0)…" }
                         ?? (printer.file == nil ? "Load a .gcode file to see it in 3D" : "No extrusion moves found in this file"))
                        .font(.callout)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 180)
            }
        } label: { Label("Print view", systemImage: "cube.transparent") }
    }

    private func load(_ file: GCodeFile) {
        let isNew = controller.loadedID != file.id
        controller.load(file.toolpath, layerCount: file.layerCount, id: file.id, colors: colors, filament: filamentRGB)
        if isNew { maxLayer = Double(file.layerCount) }
        refresh()
    }

    private func refresh() {
        controller.update(byte: printer.fileByte,
                          maxLayer: Int(maxLayer.rounded()),
                          hideRemaining: hideRemaining)
    }
}

/// Colour key for the feature types in the loaded file.
struct FeatureLegend: View {
    let features: Set<UInt8>

    var body: some View {
        let shown = features.sorted().filter { Int($0) < Toolpath.featureList.count }
        if shown.count > 1 {
            HStack(spacing: 14) {
                ForEach(shown, id: \.self) { index in
                    let f = Toolpath.featureList[Int(index)]
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color(red: Double(f.color.r), green: Double(f.color.g), blue: Double(f.color.b)))
                            .frame(width: 8, height: 8)
                        Text(f.name).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
        }
    }
}

struct FilamentLegend: View {
    let filament: RGB

    var body: some View {
        HStack(spacing: 14) {
            swatch(filament, "Printed")
            swatch(ColorMath.highlight(for: filament), "Current layer")
            swatch((0.55, 0.55, 0.58), "Remaining")
            Spacer()
        }
    }

    private func swatch(_ c: RGB, _ name: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(Color(.sRGB, red: Double(c.r), green: Double(c.g), blue: Double(c.b))).frame(width: 8, height: 8)
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
    }
}
