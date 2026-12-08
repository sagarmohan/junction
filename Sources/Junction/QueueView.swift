import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The print queue window: reorder by dragging, preview in 3D, remove, and print.
struct QueueView: View {
    @Environment(PrinterModel.self) private var printer
    @State private var queue = PrintQueue.shared
    @State private var showImporter = false
    @State private var confirm: PendingAction?
    @State private var errorText: String?
    @State private var cards: [URL] = []
    @Environment(\.openWindow) private var openWindow

    struct PendingAction: Identifiable {
        let id = UUID()
        let item: QueueItem
        let method: QueuePrintMethod
    }

    var body: some View {
        @Bindable var queue = queue
        VStack(spacing: 0) {
            if let job = printer.hostJob {
                HostJobBanner(job: job)
                Divider()
            }
            HSplitView {
                list
                    .frame(minWidth: 260, idealWidth: 300, maxWidth: 420)
                detail
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 760, minHeight: 520)
        .toolbar {
            ToolbarItemGroup {
                Button { showImporter = true } label: { Label("Add G-code", systemImage: "plus") }
                    .labelStyle(.titleAndIcon)
                    .help("Add .gcode files to the queue")
                Button { if let id = queue.selection { queue.remove(id) } } label: { Label("Remove", systemImage: "trash") }
                    .labelStyle(.titleAndIcon)
                    .disabled(queue.selection == nil)
                    .help("Remove the selected print from the queue")
                Button { openWindow(id: "claude-setup") } label: { Label("Connect to Claude", systemImage: "sparkles") }
                    .labelStyle(.titleAndIcon)
                    .help("Let Claude add G-code to this queue")
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [UTType(filenameExtension: "gcode") ?? .data, .data],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { urls.forEach { queue.add($0) } }
        }
        .onAppear {
            queue.loadPreview(for: queue.selection)
            if printer.canControl && printer.hostJob?.isActive != true { printer.listSDFiles() }
            cards = PrintQueue.mountedCards()
        }
        .onChange(of: queue.selection) { queue.loadPreview(for: queue.selection) }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in cards = PrintQueue.mountedCards() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in cards = PrintQueue.mountedCards() }
        .confirmationDialog(confirm.map { title(for: $0) } ?? "", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                            presenting: confirm) { action in
            Button(action.method.title) { run(action) }
            if action.method == .uploadAndPrint {
                // Offer the no-print choice here too, for when the file should just go on the card.
                Button("Upload to SD only") { run(PendingAction(item: action.item, method: .uploadOnly)) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { action in
            Text(message(for: action))
        }
        .alert("Couldn't start", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK") {}
        } message: { Text(errorText ?? "") }
    }

    // MARK: - List

    private var list: some View {
        @Bindable var queue = queue
        return VStack(spacing: 0) {
            TipCard(.queue).padding(10)
            if queue.items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray").font(.largeTitle)
                    Text("The queue is empty").font(.headline)
                    Text("Drop .gcode files here, press +, or ask Claude to add one.")
                        .font(.callout).multilineTextAlignment(.center)
                    ClaudeConnectionStatus().font(.caption)
                    Button("Connect to Claude…") { openWindow(id: "claude-setup") }
                }
                .foregroundStyle(.secondary)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $queue.selection) {
                    ForEach(Array(queue.items.enumerated()), id: \.element.id) { index, item in
                        QueueRow(index: index + 1, item: item, analyzing: queue.analyzing.contains(item.id),
                                 active: printer.hostJob?.isActive == true && printer.hostJob?.itemID == item.id)
                            .tag(item.id)
                            .contextMenu { contextMenu(for: item) }
                    }
                    .onMove { queue.move(fromOffsets: $0, toOffset: $1) }
                }
                .onDeleteCommand { if let id = queue.selection { queue.remove(id) } }
            }
            if let err = queue.lastError {
                Text(err).font(.caption).foregroundStyle(.red).padding(6)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter { PrintQueue.gcodeExtensions.contains($0.pathExtension.lowercased()) }
            files.forEach { queue.add($0) }
            return !files.isEmpty
        }
    }

    @ViewBuilder
    private func contextMenu(for item: QueueItem) -> some View {
        ForEach(QueuePrintMethod.allCases) { method in
            Button(method.title + "…") { confirm = PendingAction(item: item, method: method) }
                .disabled(!printer.canPrintFromQueue)
        }
        Divider()
        Button("Show in Dashboard") { printer.loadFile(queue.url(of: item)) }
        Button("Show in Finder") { queue.revealInFinder(item) }
        Divider()
        Button("Remove from Queue", role: .destructive) { queue.remove(item.id) }
            .disabled(printer.hostJob?.isActive == true && printer.hostJob?.itemID == item.id)
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        if let item = queue.item(queue.selection) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header(item)
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 14) {
                        GridRow {
                            StatTile(title: "Layers", value: item.layers.map(String.init) ?? "—", systemImage: "square.stack.3d.up")
                            StatTile(title: "Slicer estimate", value: duration(item.estimatedSeconds), systemImage: "hourglass")
                            StatTile(title: "Filament", value: filament(item), systemImage: "scribble.variable")
                        }
                    }
                    GroupBox {
                        Group {
                            if let preview = queue.preview, preview.id == item.id, !preview.file.toolpath.isEmpty {
                                QueuePreview(file: preview.file)
                            } else {
                                VStack(spacing: 6) {
                                    ProgressView().controlSize(.small)
                                    Text("Reading the file…").font(.callout).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                        .frame(minHeight: 320)
                    } label: { Label("Preview", systemImage: "cube.transparent") }
                    actions(item)
                }
                .padding(20)
            }
        } else {
            Text("Select a print")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func header(_ item: QueueItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Name", text: Binding(get: { item.name }, set: { queue.rename(item.id, to: $0) }))
                .textFieldStyle(.plain)
                .font(.title2.weight(.semibold))
            HStack(spacing: 10) {
                SourceBadge(source: item.source)
                Text("Added \(item.addedAt.formatted(date: .abbreviated, time: .shortened))")
                Text(ByteCountFormatter.string(fromByteCount: Int64(item.bytes), countStyle: .file))
                if let sd = item.sdName { Label("On SD card as \(sd)", systemImage: "sdcard") }
                if let printed = item.lastPrintedAt { Label("Printed \(printed.formatted(.relative(presentation: .named)))", systemImage: "checkmark.circle") }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if let note = item.note, !note.isEmpty {
                Text(note).font(.callout).padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private func actions(_ item: QueueItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TipCard(.printMethods)
            HStack(spacing: 10) {
                Button {
                    confirm = PendingAction(item: item, method: .uploadAndPrint)
                } label: {
                    Label("Upload to SD and print", systemImage: "printer.fill")
                        .padding(.horizontal, 6)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .disabled(!printer.canPrintFromQueue)

                Button {
                    confirm = PendingAction(item: item, method: .uploadOnly)
                } label: {
                    Label("Upload to SD only", systemImage: "sdcard")
                        .padding(.horizontal, 6)
                }
                .controlSize(.large)
                .disabled(!printer.canPrintFromQueue)
                .help("Copy the file onto the printer's SD card without starting it")

                Menu("More") {
                    Button("Print over USB…") { confirm = PendingAction(item: item, method: .stream) }
                        .disabled(!printer.canPrintFromQueue)
                    Divider()
                    if cards.isEmpty {
                        Text("No SD card in this Mac")
                    } else {
                        ForEach(cards, id: \.self) { card in
                            Button("Copy to “\(card.lastPathComponent)” and eject") { copy(item, to: card) }
                        }
                    }
                    Divider()
                    Button("Show in Dashboard") { printer.loadFile(queue.url(of: item)) }
                    Button("Show in Finder") { queue.revealInFinder(item) }
                }
                .controlSize(.large)
                .fixedSize()
                GuideButton(topic: .printMethods)
            }
            if let reason = printer.queueBlockReason {
                Label(reason, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Uploading copies the file onto the printer's SD card over USB (about 2–4 KB/s), then prints it from the card, so the print doesn't depend on the Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Actions

    private func title(for action: PendingAction) -> String {
        switch action.method {
        case .uploadAndPrint: return "Upload “\(action.item.name)” and print it?"
        case .uploadOnly: return "Upload “\(action.item.name)” to the SD card?"
        case .stream: return "Print “\(action.item.name)” over USB?"
        }
    }

    private func message(for action: PendingAction) -> String {
        let time = action.item.bytes > 0 ? " Copying \(ByteCountFormatter.string(fromByteCount: Int64(action.item.bytes), countStyle: .file)) takes roughly \(duration(Double(action.item.bytes) * 0.7 / 3000))." : ""
        switch action.method {
        case .uploadAndPrint:
            return "Junction writes the file to the printer's SD card, then starts it. The printer will heat up and move. Make sure the bed is clear.\(time)"
        case .uploadOnly:
            return "Junction writes the file to the printer's SD card. Nothing heats or moves.\(time)"
        case .stream:
            return "The printer will heat up and move as soon as Junction starts sending. The Mac must stay on and connected for the whole print; if it sleeps or the cable comes out, the print stops. Make sure the bed is clear."
        }
    }

    private func run(_ action: PendingAction) {
        do {
            try printer.startQueuePrint(action.item, method: action.method)
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func copy(_ item: QueueItem, to card: URL) {
        do {
            let dest = try queue.copy(item, toCard: card, eject: true)
            queue.lastError = nil
            NSSound(named: "Glass")?.play()
            queue.update(item.id) { $0.note = ($0.note.map { $0 + "\n" } ?? "") + "Copied to SD card as \(dest.lastPathComponent)." }
        } catch {
            errorText = "Couldn't copy to the card: \(error.localizedDescription)"
        }
        cards = PrintQueue.mountedCards()
    }

    private func filament(_ item: QueueItem) -> String {
        if let g = item.filamentG { return String(format: "%.1f g", g) }
        if let mm = item.filamentMM { return String(format: "%.2f m", mm / 1000) }
        return "—"
    }
}

/// One row in the queue list.
struct QueueRow: View {
    let index: Int
    let item: QueueItem
    let analyzing: Bool
    let active: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text("\(index)")
                .font(.callout.weight(.semibold)).monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.name).lineLimit(1)
                    if item.source == "Claude" { SourceBadge(source: item.source) }
                }
                HStack(spacing: 8) {
                    if analyzing { Text("Reading…") }
                    if let l = item.layers { Text("\(l) layers") }
                    if item.estimatedSeconds != nil { Text(duration(item.estimatedSeconds)) }
                    if let g = item.filamentG { Text(String(format: "%.1f g", g)) }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if active { Image(systemName: "printer.fill").foregroundStyle(Color.accentColor) }
        }
        .padding(.vertical, 3)
    }
}

struct SourceBadge: View {
    let source: String
    var body: some View {
        Label(source == "Claude" ? "From Claude" : source, systemImage: source == "Claude" ? "sparkles" : "folder")
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(source == "Claude" ? Color.orange.opacity(0.18) : Color.secondary.opacity(0.15), in: Capsule())
    }
}

/// Progress of the current upload or USB print, with pause and cancel.
struct HostJobBanner: View {
    @Environment(PrinterModel.self) private var printer
    let job: HostJob
    @State private var confirmCancel = false

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: job.mode.isUpload ? "sdcard" : "cable.connector")
                .font(.title2)
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.callout.weight(.semibold))
                if job.isActive {
                    ProgressView(value: job.fraction)
                }
                Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            if job.mode == .stream && job.isActive {
                if job.phase == .paused {
                    Button("Resume") { printer.resumeQueueStream() }
                } else {
                    Button("Pause") { printer.pauseQueueStream() }
                }
            }
            if job.isActive {
                Button(job.mode.isUpload ? "Cancel upload" : "Stop print", role: .destructive) { confirmCancel = true }
            } else {
                Button("Dismiss") { printer.hostJob = nil }
            }
        }
        .padding(12)
        .background(color.opacity(0.08))
        .confirmationDialog(job.mode.isUpload ? "Cancel the upload?" : "Stop the print?", isPresented: $confirmCancel) {
            Button(job.mode.isUpload ? "Cancel upload" : "Stop print", role: .destructive) { printer.cancelQueueJob() }
        } message: {
            Text(job.mode.isUpload
                 ? "The partial file is deleted from the SD card."
                 : "Junction stops sending, turns the heaters and fan off, lifts the nozzle 10 mm and turns the motors off. The print can't be resumed.")
        }
    }

    private var color: Color {
        switch job.phase {
        case .running: return .accentColor
        case .paused: return .orange
        case .done: return .green
        case .failed, .cancelled: return .red
        }
    }

    private var title: String {
        let what: String
        switch job.mode {
        case .stream: what = "Printing “\(job.name)” over USB"
        case .upload(let sd, let thenPrint): what = "Uploading “\(job.name)” as \(sd)" + (thenPrint ? ", then printing" : "")
        }
        switch job.phase {
        case .running: return what
        case .paused: return what + " (paused)"
        case .done: return job.mode.isUpload ? "Uploaded “\(job.name)”" : "Finished “\(job.name)”"
        case .failed(let reason): return "Stopped: \(reason)"
        case .cancelled: return "Cancelled “\(job.name)”"
        }
    }

    private var detail: String {
        var parts = ["\(Int((job.fraction * 100).rounded(.down)))%",
                     "\(ByteCountFormatter.string(fromByteCount: Int64(job.bytesDone), countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: Int64(job.bytesTotal), countStyle: .file))"]
        if let rate = job.bytesPerSecond, job.mode.isUpload { parts.append(String(format: "%.1f KB/s", rate / 1000)) }
        if let left = job.uploadSecondsLeft, job.isActive { parts.append("\(duration(left)) left") }
        if job.resends > 0 { parts.append("\(job.resends) resent") }
        return parts.joined(separator: " · ")
    }
}

/// A 3D preview of a queued file, using the print view's renderer.
struct QueuePreview: View {
    let file: GCodeFile
    @State private var controller = ToolpathScene()
    @AppStorage("printViewColors") private var colors: PrintViewColors = .filament
    @AppStorage("filamentColor") private var filamentHex = PrintViewColors.defaultFilamentHex
    @AppStorage("filamentFromGCode") private var followGCode = false

    var body: some View {
        ToolpathView(controller: controller, fileID: file.id)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .onAppear { load() }
            .onChange(of: file.id) { load() }
            .onChange(of: colors) { load() }
            .onChange(of: filamentHex) { load() }
            .onChange(of: followGCode) { load() }
    }

    private func load() {
        let rgb = PrintViewColors.filamentRGB(for: file, manualHex: filamentHex, followGCode: followGCode)
        controller.load(file.toolpath, layerCount: file.layerCount, id: file.id, colors: colors, filament: rgb)
        controller.update(byte: nil, maxLayer: file.layerCount, hideRemaining: false)
    }
}

/// "Up next" in the main window's Print panel, with a link to the queue.
struct QueueSummaryRow: View {
    @State private var queue = PrintQueue.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "list.number").foregroundStyle(.secondary)
            if let next = queue.items.first {
                Text("Up next: ").foregroundStyle(.secondary) + Text(next.name).fontWeight(.medium)
                if queue.items.count > 1 {
                    Text("· \(queue.items.count) in the queue").foregroundStyle(.secondary)
                }
            } else {
                Text("The print queue is empty").foregroundStyle(.secondary)
            }
            Spacer()
            Button("Print Queue…") {
                openWindow(id: "queue")
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        .font(.callout)
        .lineLimit(1)
    }
}

/// "Print Queue…" in the Printer menu.
struct QueueMenuButton: View {
    @Environment(\.openWindow) private var openWindow
    var withShortcut = true

    var body: some View {
        let button = Button("Print Queue…") {
            openWindow(id: "queue")
            NSApp.activate(ignoringOtherApps: true)
        }
        if withShortcut {
            button.keyboardShortcut("j", modifiers: [.command])
        } else {
            button
        }
    }
}
