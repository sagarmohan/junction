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
    /// A file that's only on the printer's card, selected in the list.
    @State private var cardSelection: String?
    @State private var cardConfirm: ControlPanelView.PendingAction?
    @State private var deleteAll: SDDeleteAllRequest?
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
            if let d = printer.sdDeletion {
                SDDeletionStatus(deletion: d).padding(.horizontal, 12).padding(.vertical, 8)
                Divider()
            }
            statusStrip
            Divider()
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
            let onCard = printer.cardFile(for: action.item) != nil
            Button(onCard && action.method == .uploadAndPrint ? "Print" : action.method.title) { run(action) }
            if action.method == .uploadAndPrint && !onCard {
                // Offer the no-print choice here too, for when the file should just go on the card.
                Button("Put on card only") { run(PendingAction(item: action.item, method: .uploadOnly)) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { action in
            Text(message(for: action))
        }
        .confirmationDialog(cardConfirm?.title ?? "", isPresented: Binding(get: { cardConfirm != nil }, set: { if !$0 { cardConfirm = nil } }),
                            presenting: cardConfirm) { p in
            Button(p.button, role: p.destructive ? .destructive : nil) { p.action() }
            Button("Cancel", role: .cancel) {}
        } message: { p in Text(p.message) }
        .sheet(item: $deleteAll) { request in
            SDDeleteAllSheet(request: request) {
                if let sel = cardSelection, (request.files + request.hidden).contains(where: { $0.id == sel }) { cardSelection = nil }
            }
        }
        .alert("Couldn't start", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK") {}
        } message: { Text(errorText ?? "") }
    }

    // MARK: - List

    private var list: some View {
        return VStack(spacing: 0) {
            TipCard(.queue).padding(10)
            if queue.items.isEmpty && printer.cardOnlyFiles.isEmpty && printer.sdHiddenFiles.isEmpty {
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
                List(selection: listSelection) {
                    let ready = printer.queueReadyOnCard
                    let waiting = printer.queueWaiting
                    let cardOnly = printer.cardOnlyFiles
                    if !ready.isEmpty {
                        Section {
                            ForEach(ready) { item in row(item, onCard: true) }
                                .onMove { queue.move(within: ready.map(\.id), fromOffsets: $0, toOffset: $1) }
                        } header: {
                            groupHeader("Ready on the card", ready.count) {
                                Text("Starts instantly").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if !waiting.isEmpty {
                        Section {
                            ForEach(waiting) { item in row(item, onCard: false) }
                                .onMove { queue.move(within: waiting.map(\.id), fromOffsets: $0, toOffset: $1) }
                        } header: {
                            groupHeader("Waiting to go on the card", waiting.count) {
                                if queue.uploadingAll {
                                    Text("Uploading one by one…").font(.caption).foregroundStyle(.secondary)
                                } else {
                                    Button("Upload all to card") { printer.uploadAllToCard() }
                                        .controlSize(.small)
                                        .disabled(!printer.canPrintFromQueue)
                                        .help(printer.queueBlockReason ?? "Put every waiting file on the printer's card, one after another, without printing")
                                }
                            }
                        }
                    }
                    let hidden = printer.sdHiddenFiles
                    if !cardOnly.isEmpty || !hidden.isEmpty {
                        Section {
                            ForEach(printer.cardListFiles) { file in
                                CardFileRow(file: file)
                                    .tag(QueueSelection.card(file.id))
                                    .contextMenu {
                                        Button("Print…") { confirmCardPrint(file) }.disabled(!printer.canMove)
                                        Button("Delete…", role: .destructive) { confirmCardDelete([file]) }
                                            .disabled(!printer.canManageSDFiles)
                                    }
                            }
                        } header: {
                            groupHeader("Only on the card", cardOnly.count) {
                                Button("Delete all…") { deleteAll = .init(files: cardOnly, hidden: hidden) }
                                    .controlSize(.small)
                                    .disabled(!printer.canManageSDFiles)
                            }
                        } footer: {
                            if !hidden.isEmpty && !printer.showHiddenSDFiles {
                                Text("\(hidden.count) hidden file\(hidden.count == 1 ? "" : "s") (Mac Trash, ._ files, Spotlight) not shown.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .onDeleteCommand {
                    if let id = queue.selection { queue.remove(id) }
                    else if let name = cardSelection, let f = printer.cardListFiles.first(where: { $0.id == name }) { confirmCardDelete([f]) }
                }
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
        if printer.cardFile(for: item) != nil {
            Button("Print from Card…") { confirm = PendingAction(item: item, method: .uploadAndPrint) }
                .disabled(!printer.canPrintFromQueue)
            Button("Print over USB…") { confirm = PendingAction(item: item, method: .stream) }
                .disabled(!printer.canPrintFromQueue)
        } else {
            ForEach(QueuePrintMethod.allCases) { method in
                Button(method.title + "…") { confirm = PendingAction(item: item, method: method) }
                    .disabled(!printer.canPrintFromQueue)
            }
        }
        Divider()
        QueueMoveMenu(item: item)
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
        } else if let name = cardSelection, let file = (printer.sdFiles + printer.sdHiddenFiles).first(where: { $0.id == name }) {
            cardDetail(file)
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
                if let f = printer.cardFile(for: item) {
                    Label("On the card as \(f.name)", systemImage: "sdcard.fill").foregroundStyle(.green)
                } else {
                    Label("Not on the card yet", systemImage: "arrow.up.circle")
                }
                if let printed = item.lastPrintedAt { Label("Printed \(printed.formatted(.relative(presentation: .named)))", systemImage: "checkmark.circle") }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            moveButtons(item)
            if let note = item.note, !note.isEmpty {
                Text(note).font(.callout).padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    /// Visible Move Up / Move Down (⌥⌘↑ / ⌥⌘↓), so reordering doesn't depend on finding drag.
    private func moveButtons(_ item: QueueItem) -> some View {
        let group = printer.queueGroupIDs(of: item)
        let i = group.firstIndex(of: item.id) ?? 0
        return HStack(spacing: 8) {
            Text("Place \(i + 1) of \(group.count) \(printer.cardFile(for: item) != nil ? "ready on the card" : "waiting")")
                .font(.caption).foregroundStyle(.secondary)
            Button { queue.nudge(item.id, .up, within: group) } label: {
                Label("Move Up", systemImage: "arrow.up")
            }
            .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            .disabled(i == 0)
            Button { queue.nudge(item.id, .down, within: group) } label: {
                Label("Move Down", systemImage: "arrow.down")
            }
            .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            .disabled(i >= group.count - 1)
            Button("Move to Top") { queue.nudge(item.id, .top, within: group) }
                .disabled(i == 0)
        }
        .controlSize(.small)
    }

    private func actions(_ item: QueueItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TipCard(.printMethods)
            HStack(spacing: 10) {
                let cardFile = printer.cardFile(for: item)
                Button {
                    confirm = PendingAction(item: item, method: .uploadAndPrint)
                } label: {
                    Label(cardFile != nil ? "Print from card" : "Put on card and print", systemImage: "printer.fill")
                        .padding(.horizontal, 6)
                }
                .controlSize(.large)
                .buttonStyle(ControlButtonStyle(kind: .primary))
                .disabled(!printer.canPrintFromQueue)

                if cardFile == nil {
                    Button {
                        confirm = PendingAction(item: item, method: .uploadOnly)
                    } label: {
                        Label("Put on card", systemImage: "sdcard")
                            .padding(.horizontal, 6)
                    }
                    .controlSize(.large)
                    .disabled(!printer.canPrintFromQueue)
                    .help("Copy the file onto the printer's SD card without starting it")
                }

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
                    if let f = printer.cardFile(for: item) {
                        Divider()
                        Button("Delete from the Card…", role: .destructive) { confirmCardDelete([f]) }
                            .disabled(!printer.canManageSDFiles)
                    }
                }
                .controlSize(.large)
                .fixedSize()
                GuideButton(topic: .printMethods)
            }
            if let reason = printer.queueBlockReason {
                Label(reason, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
            } else {
                Text(printer.cardFile(for: item) != nil
                     ? "It's already on the printer's card, so it starts right away and doesn't depend on the Mac."
                     : "Putting it on the card copies it over USB (about 2–4 KB/s). Then it prints from the card, so the print doesn't depend on the Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Actions

    private func title(for action: PendingAction) -> String {
        switch action.method {
        case .uploadAndPrint:
            return printer.cardFile(for: action.item) != nil ? "Print “\(action.item.name)” from the card?" : "Put “\(action.item.name)” on the card and print it?"
        case .uploadOnly: return "Put “\(action.item.name)” on the SD card?"
        case .stream: return "Print “\(action.item.name)” over USB?"
        }
    }

    private func message(for action: PendingAction) -> String {
        let time = action.item.bytes > 0 ? " Copying \(ByteCountFormatter.string(fromByteCount: Int64(action.item.bytes), countStyle: .file)) takes roughly \(duration(Double(action.item.bytes) * 0.7 / 3000))." : ""
        switch action.method {
        case .uploadAndPrint:
            if let f = printer.cardFile(for: action.item) {
                return "It's already on the printer's SD card as \(f.name), so it starts right away. The printer will heat up and move. Make sure the bed is clear."
            }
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

    // MARK: - The card

    enum QueueSelection: Hashable {
        case item(UUID)
        case card(String)
    }

    private var listSelection: Binding<QueueSelection?> {
        Binding(
            get: { queue.selection.map { .item($0) } ?? cardSelection.map { .card($0) } },
            set: { value in
                switch value {
                case .item(let id): cardSelection = nil; queue.selection = id
                case .card(let name): queue.selection = nil; cardSelection = name
                case nil: queue.selection = nil; cardSelection = nil
                }
            })
    }

    private func row(_ item: QueueItem, onCard: Bool) -> some View {
        QueueRow(index: (queue.items.firstIndex { $0.id == item.id } ?? 0) + 1, item: item,
                 analyzing: queue.analyzing.contains(item.id),
                 active: printer.hostJob?.isActive == true && printer.hostJob?.itemID == item.id,
                 onCard: onCard)
            .tag(QueueSelection.item(item.id))
            .contextMenu { contextMenu(for: item) }
    }

    private func groupHeader<Trailing: View>(_ title: String, _ count: Int, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack {
            Text("\(title) · \(count)")
            Spacer()
            trailing()
        }
    }

    /// The file on the printer's card that isn't in the queue: print it or delete it.
    private func cardDetail(_ file: SDFile) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(file.displayName).font(.title2.weight(.semibold))
            HStack(spacing: 10) {
                Label("Only on the printer's card", systemImage: "sdcard")
                if let size = file.size { Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) }
                if let date = file.date { Text(date.formatted(date: .abbreviated, time: .shortened)) }
                if file.displayName != file.name { Text(file.name) }
            }
            .font(.caption).foregroundStyle(.secondary)
            Text("Junction doesn't have a copy of this file, so there's no preview. Print it as it is, or delete it to tidy up the card.")
                .font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button { confirmCardPrint(file) } label: {
                    Label("Print from card", systemImage: "printer.fill").padding(.horizontal, 6)
                }
                .buttonStyle(ControlButtonStyle(kind: .primary))
                .disabled(!printer.canMove)
                Button(role: .destructive) { confirmCardDelete([file]) } label: {
                    Label("Delete from card", systemImage: "trash").padding(.horizontal, 6)
                }
                .disabled(!printer.canManageSDFiles)
            }
            .controlSize(.large)
            if let reason = printer.queueBlockReason {
                Label(reason, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Auto-upload switch and "Check card", above the list.
    private var statusStrip: some View {
        @Bindable var queue = queue
        return HStack(spacing: 12) {
            Toggle("Put the next file on the card when a print finishes", isOn: $queue.autoUploadNext)
                .toggleStyle(.switch)
                .controlSize(.small)
            Spacer()
            SDHiddenFilesToggle().controlSize(.small)
            Button { printer.listSDFiles() } label: { Label("Check card", systemImage: "arrow.clockwise") }
                .controlSize(.small)
                .disabled(!printer.canControl || printer.hostJob?.isActive == true)
                .help("Read the list of files on the printer's SD card (M20)")
        }
        .font(.callout)
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    private func confirmCardPrint(_ file: SDFile) {
        cardConfirm = .init(
            title: "Print \(file.displayName) from the card?",
            message: "The printer will heat up and run the file's start G-code, including homing and leveling. Make sure the bed is clear.",
            button: "Print") { printer.startPrint(file) }
    }

    private func confirmCardDelete(_ files: [SDFile]) {
        guard !files.isEmpty else { return }
        cardConfirm = .init(
            title: files.count == 1 ? "Delete \(files[0].displayName) from the card?" : "Delete \(files.count) files from the card?",
            message: "This removes \(files.count == 1 ? "it" : "them") from the printer's SD card for good. It can't be undone.",
            button: "Delete", destructive: true) {
                printer.deleteSDFiles(files)
                if let sel = cardSelection, files.contains(where: { $0.id == sel }) { cardSelection = nil }
            }
    }

    private func filament(_ item: QueueItem) -> String {
        if let g = item.filamentG { return String(format: "%.1f g", g) }
        if let mm = item.filamentMM { return String(format: "%.2f m", mm / 1000) }
        return "—"
    }
}

/// A file that's only on the printer's card.
struct CardFileRow: View {
    let file: SDFile

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: file.isSystemFile ? "eye.slash" : "doc").foregroundStyle(.secondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(file.displayName).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(file.isSystemFile ? .secondary : .primary)
                HStack(spacing: 8) {
                    if let size = file.size { Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) }
                    if let date = file.date { Text(date.formatted(date: .abbreviated, time: .omitted)) }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 3)
    }
}

/// One row in the queue list.
struct QueueRow: View {
    let index: Int
    let item: QueueItem
    let analyzing: Bool
    let active: Bool
    var onCard = false

    var body: some View {
        HStack(spacing: 10) {
            DragHandle()
            Image(systemName: onCard ? "sdcard.fill" : "arrow.up.circle")
                .foregroundStyle(onCard ? Color.green : Color.orange)
                .frame(width: 18)
            Text("\(index)")
                .font(.callout.weight(.semibold)).monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.name).lineLimit(1)
                    if SourceBadge.isAgent(item.source) || SourceBadge.isWatchFolder(item.source) { SourceBadge(source: item.source) }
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

/// Move to Top / Up / Down / to Bottom for one queue item, within its group.
struct QueueMoveMenu: View {
    @Environment(PrinterModel.self) private var printer
    let item: QueueItem

    var body: some View {
        let group = printer.queueGroupIDs(of: item)
        let i = group.firstIndex(of: item.id) ?? 0
        let queue = PrintQueue.shared
        Button("Move to Top") { queue.nudge(item.id, .top, within: group) }.disabled(i == 0)
        Button("Move Up") { queue.nudge(item.id, .up, within: group) }.disabled(i == 0)
        Button("Move Down") { queue.nudge(item.id, .down, within: group) }.disabled(i >= group.count - 1)
        Button("Move to Bottom") { queue.nudge(item.id, .bottom, within: group) }.disabled(i >= group.count - 1)
    }
}

/// The grip shown on queue rows so it's clear they can be dragged.
struct DragHandle: View {
    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.caption)
            .foregroundStyle(.tertiary)
            .help("Drag to change the order, or right-click › Move Up / Move Down")
    }
}

/// "Deleting 3 of 12…", then what happened, for deleting files from the printer's card.
struct SDDeletionStatus: View {
    @Environment(PrinterModel.self) private var printer
    let deletion: SDDeletion
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if deletion.isRunning {
                    ProgressView(value: deletion.fractionDone)
                        .progressViewStyle(.circular).controlSize(.small)
                } else {
                    Image(systemName: deletion.failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(deletion.failed ? Color.orange : Color.green)
                }
                Text(deletion.summary)
                    .font(compact ? .caption : .callout)
                    .lineLimit(compact ? 4 : 3)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !deletion.isRunning {
                    Button("OK") { printer.sdDeletion = nil }
                        .buttonStyle(.link).font(.caption)
                }
            }
            let details = deletion.details
            if !details.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(details.prefix(6).enumerated()), id: \.offset) { _, line in
                        Text("• " + line).lineLimit(2)
                    }
                    if details.count > 6 {
                        Text("and \(details.count - 6) more (all listed in the Console)")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            }
        }
    }
}

struct SourceBadge: View {
    let source: String
    /// Items an AI agent added through junction-mcp.
    @MainActor static func isAgent(_ source: String) -> Bool {
        source == "Claude" || source == "Muse"
    }
    /// Items picked up from a watch folder.
    @MainActor static func isWatchFolder(_ source: String) -> Bool {
        !isAgent(source) && WatchFolders.shared.isFolderLabel(source)
    }

    var body: some View {
        Label(Self.isAgent(source) || Self.isWatchFolder(source) ? "From \(source)" : source,
              systemImage: Self.isAgent(source) ? "sparkles" : Self.isWatchFolder(source) ? "tray.and.arrow.down" : "folder")
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Self.isAgent(source) ? Color.orange.opacity(0.18) : Color.secondary.opacity(0.15), in: Capsule())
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
