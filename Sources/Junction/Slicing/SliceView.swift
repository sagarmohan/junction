import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The Slice window: models on the bed, a short settings panel, and Slice.
struct SliceView: View {
    @State private var session = SliceSession.shared
    @State private var integration = SlicerIntegration.shared
    @State private var presets = PresetStore.shared
    @State private var bed = BedScene()
    @State private var layers = ToolpathScene()
    @State private var showLayers = false
    @State private var showImporter = false
    @State private var savingPreset = false
    @State private var presetName = ""
    @State private var showLog = false
    @AppStorage("filamentColor") private var filamentHex = PrintViewColors.defaultFilamentHex
    @Environment(\.openSettings) private var openSettings

    private var filamentRGB: RGB { ColorMath.rgb(hex: filamentHex) ?? (0, 0.68, 0.26) }
    private var filamentNSColor: NSColor {
        let c = filamentRGB
        return NSColor(srgbRed: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: 1)
    }

    static let modelTypes: [UTType] = ["stl", "obj", "3mf"].compactMap { UTType(filenameExtension: $0) }

    var body: some View {
        HSplitView {
            preview
                .frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
            inspector
                .frame(minWidth: 320, idealWidth: 340, maxWidth: 380, maxHeight: .infinity)
        }
        .toolbar { toolbar }
        .navigationTitle("Slice")
        .navigationSubtitle(session.models.isEmpty ? "Ender 3 V2 3D Printer" : "\(session.jobName) · Ender 3 V2 3D Printer")
        .fileImporter(isPresented: $showImporter, allowedContentTypes: Self.modelTypes, allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { urls.forEach { session.open($0) } }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in
                        if PrintQueue.gcodeExtensions.contains(url.pathExtension.lowercased()) {
                            PrintQueue.shared.add(url)
                        } else {
                            SliceSession.shared.open(url)
                        }
                    }
                }
            }
            return true
        }
        .onChange(of: session.status) { _, status in
            if status != .sliced { showLayers = false }
        }
        .onAppear { integration.refresh() }
        .alert("Save preset", isPresented: $savingPreset) {
            TextField("Name", text: $presetName)
            Button("Save") {
                if !presetName.trimmingCharacters(in: .whitespaces).isEmpty { session.saveAsPreset(presetName) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves these settings so you can pick them again.")
        }
        .sheet(isPresented: $showLog) {
            VStack(alignment: .leading) {
                Text("Slicer output").font(.headline)
                ScrollView {
                    Text(session.lastLog.isEmpty ? "No output." : session.lastLog)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack { Spacer(); Button("Close") { showLog = false }.keyboardShortcut(.defaultAction) }
            }
            .padding()
            .frame(width: 640, height: 420)
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("View", selection: $showLayers) {
                Text("Model").tag(false)
                Text("Layers preview").tag(true)
            }
            .pickerStyle(.segmented)
            .disabled(session.result == nil)
            .help(session.result == nil ? "Slice to see the layers" : "Switch between the model and the sliced layers")
        }
        ToolbarItem(placement: .primaryAction) {
            Button { showImporter = true } label: { Label("Add model", systemImage: "plus") }
                .help("Add an STL, 3MF or OBJ model (or drop one on the window)")
        }
    }

    // MARK: - Preview

    private var preview: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(white: 0.93), Color(white: 0.86)], startPoint: .top, endPoint: .bottom)
            if showLayers, let file = session.result {
                ToolpathView(controller: layers, fileID: file.id)
                    .onAppear { loadLayers(file) }
                    .onChange(of: file.id) { _, _ in loadLayers(file) }
            } else {
                BedView(controller: bed, session: session, revision: session.revision,
                        selection: session.selection, color: filamentNSColor)
            }
            if !showLayers { tools.padding(14) }
            if session.models.isEmpty, !showLayers { emptyState }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { modelBar }
    }

    /// Opens Settings on its Slicer tab.
    private func openSlicerSettings() {
        SettingsTab.slicer.select()
        openSettings()
    }

    private func loadLayers(_ file: GCodeFile) {
        layers.load(file.toolpath, layerCount: file.layerCount, id: file.id, colors: .filament, filament: filamentRGB)
        layers.update(byte: nil, maxLayer: file.layerCount, hideRemaining: false)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "cube.transparent").font(.system(size: 40)).foregroundStyle(.secondary)
            Text("Drop an STL, 3MF or OBJ model here").font(.title3)
            Button("Choose a model…") { showImporter = true }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var tools: some View {
        let id = session.selected?.id
        return VStack(spacing: 4) {
            toolButton("Rotate 90° around Z (spin on the bed)", "rotate.right") { if let id { session.rotate(id, axis: 2) } }
            toolButton("Tip over forwards (90° around X)", "arrow.turn.down.right") { if let id { session.rotate(id, axis: 0) } }
            toolButton("Tip over sideways (90° around Y)", "arrow.turn.right.down") { if let id { session.rotate(id, axis: 1) } }
            Menu {
                ForEach([50.0, 75, 100, 125, 150, 200], id: \.self) { p in
                    Button("\(Int(p))%") { if let id { session.setScale(id, percent: p) } }
                }
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 28, height: 28)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 34, height: 34)
            .help("Scale")
            toolButton("Reset rotation and scale", "arrow.uturn.backward") { if let id { session.resetTransform(id) } }
            toolButton("Remove from the bed", "trash") { if let id { session.remove(id) } }
            toolButton("Reset the view", "scope") { bed.resetCamera() }
        }
        .padding(6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .disabled(session.models.isEmpty)
    }

    private func toolButton(_ help: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 28, height: 28)
        }
        .buttonStyle(.borderless)
        .frame(width: 34, height: 34)
        .help(help)
        .accessibilityLabel(help)
    }

    private var modelBar: some View {
        HStack(spacing: 14) {
            if session.models.count > 1 {
                Picker("Model", selection: Binding(get: { session.selected?.id }, set: { session.selection = $0 })) {
                    ForEach(session.models) { m in Text(m.name).tag(Optional(m.id)) }
                }
                .labelsHidden()
                .frame(maxWidth: 200)
            }
            if let m = session.selected {
                RoundedRectangle(cornerRadius: 3).fill(Color(nsColor: filamentNSColor)).frame(width: 10, height: 10)
                Text(m.name).fontWeight(.semibold).lineLimit(1)
                Text(String(format: "%.1f × %.1f × %.1f mm", m.size.x, m.size.y, m.size.z)).foregroundStyle(.secondary)
                Text("Scale \(Int(m.scalePercent))%").foregroundStyle(.secondary)
                if session.fits(m) {
                    Text("Fits the bed").foregroundStyle(.secondary)
                } else {
                    Label("Too big for the bed", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            }
            Spacer()
            switch session.status {
            case .loading(let name): ProgressView().controlSize(.small); Text("Opening \(name)…").foregroundStyle(.secondary)
            default: Text("Drop STL, 3MF or OBJ files here").foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: - Inspector

    private var inspector: some View {
        @Bindable var session = session
        return VStack(spacing: 0) {
            Form {
                Section {
                    HStack {
                        Picker("Preset", selection: Binding(get: { session.presetID ?? presets.standard.id },
                                                            set: { session.choosePreset($0) })) {
                            ForEach(presets.presets) { p in Text(p.name).tag(p.id) }
                        }
                        Button("Save as…") {
                            presetName = session.isEdited ? "" : (session.preset?.name ?? "")
                            savingPreset = true
                        }
                    }
                    if session.isEdited {
                        HStack {
                            Text("Edited from \(session.preset?.name ?? "the preset")").font(.caption).foregroundStyle(.orange)
                            Spacer()
                            Button("Revert") { if let id = session.presetID { session.choosePreset(id) } }
                                .buttonStyle(.link).font(.caption)
                        }
                    } else if let p = session.preset, !p.builtIn {
                        Button("Delete “\(p.name)”", role: .destructive) {
                            presets.delete(p.id)
                            session.choosePreset(presets.standard.id)
                        }
                        .buttonStyle(.link).font(.caption)
                    }
                }

                Section("Quality and strength") {
                    LabeledContent("Layer height") {
                        ChipPicker(options: SliceSettings.layerHeights.map { (String(format: "%.2f", $0), $0) },
                                   selection: $session.settings.layerHeight)
                    }
                    LabeledContent("Walls") {
                        ValuePill(value: $session.settings.walls, range: 1...8, step: 1, unit: "")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Infill")
                            Spacer()
                            Text("\(session.settings.infillPercent)%").monospacedDigit().foregroundStyle(.secondary)
                        }
                        Slider(value: Binding(get: { Double(session.settings.infillPercent) },
                                              set: { session.settings.infillPercent = Int($0.rounded()) }),
                               in: 0...100, step: 5)
                    }
                    Picker("Infill pattern", selection: $session.settings.infillPattern) {
                        ForEach(InfillPattern.allCases) { Text($0.label).tag($0) }
                    }
                }

                Section("Supports and adhesion") {
                    LabeledContent("Supports") {
                        ChipPicker(options: SupportMode.allCases.map { ($0.label, $0) }, selection: $session.settings.supports)
                    }
                    LabeledContent("Bed adhesion") {
                        ChipPicker(options: Adhesion.allCases.map { ($0.label, $0) }, selection: $session.settings.adhesion)
                    }
                }

                Section("Temperature and speed") {
                    LabeledContent("Nozzle") {
                        ValuePill(value: $session.settings.nozzleTemp, range: 180...260, step: 5, unit: "°C")
                    }
                    LabeledContent("Bed") {
                        ValuePill(value: $session.settings.bedTemp, range: 0...100, step: 5, unit: "°C")
                    }
                    LabeledContent("Speed") {
                        ChipPicker(options: SpeedMode.allCases.map { ($0.label, $0) }, selection: $session.settings.speed)
                    }
                }

                Section {
                    Button("More settings in \(integration.kind.name)…") { session.openInSlicerApp() }
                        .buttonStyle(.link)
                        .disabled(!integration.isReady || session.models.isEmpty)
                        .help("Opens the models in \(integration.kind.name) itself, for everything else")
                }
            }
            .formStyle(.grouped)

            Divider()
            footer
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            statusLine
            HStack {
                Button("Slice") { Task { await session.slice(addToQueue: false) } }
                    .disabled(!session.canSlice)
                Button {
                    Task { await session.slice(addToQueue: true) }
                } label: {
                    Text(session.result != nil ? "Add to queue" : "Slice and add to queue").frame(maxWidth: .infinity)
                }
                .buttonStyle(ControlButtonStyle(kind: .primary))
                .keyboardShortcut(.defaultAction)
                .disabled(!session.canSlice && session.result == nil)
            }
            .controlSize(.large)
            HStack(spacing: 4) {
                if integration.isReady {
                    Text("Engine: \(integration.label) ·")
                    Button("change in Settings") { openSlicerSettings() }.buttonStyle(.link)
                } else {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text("No slicer set up yet.")
                    Button("Set one up in Settings") { openSlicerSettings() }.buttonStyle(.link)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(.bar)
    }

    @ViewBuilder
    private var statusLine: some View {
        switch session.status {
        case .slicing:
            HStack { ProgressView().controlSize(.small); Text("Slicing with \(integration.kind.name)…") }.font(.callout)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 4) {
                Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.red).font(.callout).lineLimit(4)
                if !session.lastLog.isEmpty { Button("Show slicer output") { showLog = true }.buttonStyle(.link).font(.caption) }
            }
        default:
            if let file = session.result {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(estimate(file)).font(.callout)
                        Spacer()
                        if let at = session.slicedAt {
                            Text(at, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if let name = session.queuedName {
                        Label("Added “\(name)” to the queue", systemImage: "checkmark.circle.fill")
                            .font(.caption).foregroundStyle(.green)
                    }
                }
            } else if !session.models.isEmpty && !session.allFit {
                Label("A model is too big for the bed.", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.red)
            } else {
                Text(session.models.isEmpty ? "Add a model to slice." : "Ready to slice.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func estimate(_ file: GCodeFile) -> String {
        var parts: [String] = []
        if let s = file.estimatedTotalSeconds {
            let h = Int(s) / 3600, m = (Int(s) % 3600) / 60
            parts.append(h > 0 ? "\(h) h \(m) m" : "\(m) m")
        }
        if let g = file.totalFilamentG { parts.append(String(format: "%.1f g", g)) }
        parts.append("\(file.layerCount) layers")
        return "Est. " + parts.joined(separator: " · ")
    }
}

/// Window → Slice… (⇧⌘S).
struct SliceMenuButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Slice a Model…") { openWindow(id: "slice") }
            .keyboardShortcut("s", modifiers: [.command, .shift])
    }
}
