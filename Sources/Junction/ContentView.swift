import SwiftUI
import AppKit
import Charts
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(PrinterModel.self) private var printer
    @Environment(\.openWindow) private var openWindow
    @State private var queue = PrintQueue.shared
    @State private var showImporter = false
    @State private var showSDImporter = false
    /// Extra SD card files picked with ⌘-click or ⇧-click, for deleting several at once.
    @State private var sdMulti: Set<String> = []
    @State private var selection: SidebarItem?
    @State private var pending: ControlPanelView.PendingAction?
    @State private var deleteAll: SDDeleteAllRequest?
    @State private var errorText: String?
    @State private var showSplash = !LaunchScreenState.hasShown && UserDefaults.standard.object(forKey: "showLaunchScreen") as? Bool ?? true
    /// The build last opened, when this launch is the first of a newer build.
    @State private var whatsNewSince: Int?
    @State private var showGettingStarted = false
    @AppStorage("simSpeed") private var simSpeed: Double = 60
    @AppStorage("connectionExpanded") private var connectionExpanded = false
    @AppStorage("sidebar.upNextExpanded") private var upNextExpanded = true
    @AppStorage("sidebar.marketplaceExpanded") private var marketplaceExpanded = true
    @AppStorage(Marketplace.enabledKey) private var marketplaceEnabled = false
    @AppStorage("sidebar.watchingExpanded") private var watchingExpanded = true

    /// How many SD card rows show before the section scrolls on its own.
    private static let sdVisibleRows = 5
    private static let sdRowHeight: CGFloat = 24

    /// What's selected in the sidebar: a queued file or a file on the SD card.
    enum SidebarItem: Hashable {
        case queued(UUID)
        case sdFile(String)
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 260, ideal: 290, max: 380)
        } detail: {
            main
        }
        .navigationTitle("Junction")
        .toolbar { toolbar }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [UTType(filenameExtension: "gcode") ?? .data, .data]) { result in
            if case .success(let url) = result { printer.loadFile(url) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: { $0.pathExtension.lowercased() == "gcode" }) ?? urls.first else { return false }
            printer.loadFile(url)
            return true
        }
        .confirmationDialog(pending?.title ?? "",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            presenting: pending) { p in
            Button(p.button, role: p.destructive ? .destructive : nil) { p.action() }
            Button("Cancel", role: .cancel) {}
        } message: { p in
            Text(p.message)
        }
        .sheet(item: $deleteAll) { request in
            SDDeleteAllSheet(request: request) {
                sdMulti = []
                if case .sdFile(let id) = selection, (request.files + request.hidden).contains(where: { $0.id == id }) { selection = nil }
            }
        }
        .alert("Couldn't start the print", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
        .onChange(of: printer.connection) {
            // List the SD card once a connection comes up (M20 is read-only).
            if printer.connection == .connected && printer.sdFiles.isEmpty {
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(3))
                    if printer.connection == .connected && printer.sdFiles.isEmpty { printer.listSDFiles() }
                }
            }
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(selection: $selection) {
            Section("Print") {
                nowPrintingCard
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
                    .selectionDisabled()
            }

            Section(isExpanded: $upNextExpanded) {
                printQueueRows
            } header: {
                HStack {
                    Text("Print Queue")
                    Spacer()
                    GuideButton(topic: .queue)
                    Button { showSDImporter = true } label: { Image(systemName: "plus") }
                        .buttonStyle(.plain)
                        .help("Add G-code files to the Print Queue")
                    Button { printer.listSDFiles() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.plain)
                        .disabled(!printer.canControl || printer.hostJob?.isActive == true)
                        .help("Check what's on the printer's SD card (M20)")
                }
            }

            if marketplaceEnabled && Marketplace.isAvailable {
                Section(isExpanded: $marketplaceExpanded) {
                    MarketplaceSidebarRow()
                } header: {
                    HStack(spacing: 6) {
                        Text("Marketplace")
                        BetaBadge()
                    }
                }
            }

            Section("Watching", isExpanded: $watchingExpanded) {
                HStack(spacing: 8) {
                    Image(systemName: printer.fileWasAutoMatched ? "checkmark.seal" : "doc.viewfinder")
                        .foregroundStyle(printer.fileWasAutoMatched ? .green : .secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(printer.file?.name ?? "No G-code loaded").lineLimit(1).truncationMode(.middle)
                        if let file = printer.file {
                            Text("\(file.layerCount) layers · \(duration(file.estimatedTotalSeconds))")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("Drop or open the file that's printing")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .help("The G-code Junction compares against the printer's progress")
                .selectionDisabled()
                if let loading = printer.loadingFileName {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Reading \(loading)…").font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .selectionDisabled()
                }
                if let err = printer.fileError {
                    Text(err).font(.caption).foregroundStyle(.red).selectionDisabled()
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) { connectionPanel }
        .fileImporter(isPresented: $showSDImporter,
                      allowedContentTypes: [UTType(filenameExtension: "gcode") ?? .data, .data],
                      allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            let added = urls.compactMap { queue.add($0, source: "Finder") }
            if let last = added.last { selection = .queued(last.id) }
        }
    }

    /// The Print Queue: items ready on the card, items waiting to go on it, and files that
    /// are only on the card. One list, so the queue and the card can't drift apart unseen.
    @ViewBuilder
    private var printQueueRows: some View {
        let ready = printer.queueReadyOnCard
        let waiting = printer.queueWaiting
        let cardOnly = printer.cardOnlyFiles
        let hidden = printer.sdHiddenFiles
        if ready.isEmpty && waiting.isEmpty && cardOnly.isEmpty && hidden.isEmpty {
            Text(printer.canControl ? "Nothing queued. Add G-code with +, or ask Claude." : "Nothing queued. Connect to see the card.")
                .font(.callout).foregroundStyle(.secondary)
                .selectionDisabled()
        }
        if !ready.isEmpty {
            queueGroupHeader("Ready on the card", count: ready.count) { EmptyView() }
            ForEach(ready) { item in queueRow(item, onCard: true) }
                .onMove { queue.move(within: ready.map(\.id), fromOffsets: $0, toOffset: $1) }
        }
        if !waiting.isEmpty {
            queueGroupHeader("Waiting to go on the card", count: waiting.count) {
                if queue.uploadingAll {
                    Text("Uploading…").font(.caption2).foregroundStyle(.secondary)
                } else {
                    Button("Upload all") { printer.uploadAllToCard() }
                        .buttonStyle(.link).font(.caption)
                        .disabled(!printer.canPrintFromQueue)
                        .help(printer.queueBlockReason ?? "Put every waiting file on the printer's card, one after another, without printing")
                }
            }
            ForEach(waiting) { item in queueRow(item, onCard: false) }
                .onMove { queue.move(within: waiting.map(\.id), fromOffsets: $0, toOffset: $1) }
        }
        if !cardOnly.isEmpty || !hidden.isEmpty {
            queueGroupHeader("Only on the card", count: cardOnly.count) {
                Button("Delete all…") { deleteAll = .init(files: cardOnly, hidden: hidden) }
                    .buttonStyle(.link).font(.caption)
                    .disabled(!printer.canManageSDFiles)
            }
            let listed = printer.cardListFiles
            if !listed.isEmpty {
                sdFileList(listed)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    .selectionDisabled()
            }
            if !hidden.isEmpty {
                SDHiddenFilesToggle()
                    .font(.caption).controlSize(.small)
                    .selectionDisabled()
            }
        }
        if let d = printer.sdDeletion {
            SDDeletionStatus(deletion: d, compact: true)
                .selectionDisabled()
        }
        Button { showInQueue(nil) } label: {
            Label("Open Print Queue…", systemImage: "list.number")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .selectionDisabled()
    }

    private func queueGroupHeader<Trailing: View>(_ title: String, count: Int, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack {
            Text(title.uppercased() + " · \(count)")
                .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Spacer()
            trailing()
        }
        .padding(.top, 4)
        .selectionDisabled()
    }

    private func queueRow(_ item: QueueItem, onCard: Bool) -> some View {
        let uploading = printer.hostJob?.isActive == true && printer.hostJob?.itemID == item.id
        return HStack(spacing: 8) {
            DragHandle()
            Image(systemName: onCard ? "sdcard.fill" : "arrow.up.circle")
                .foregroundStyle(onCard ? Color.green : Color.orange)
                .help(onCard ? "On the printer's card as \(item.sdName ?? "")" : "Not on the card yet")
            Text(item.name).lineLimit(1).truncationMode(.middle)
            if SourceBadge.isAgent(item.source) || SourceBadge.isWatchFolder(item.source) {
                Image(systemName: "sparkles").font(.caption2).foregroundStyle(.orange).help("Added by \(item.source)")
            }
            Spacer()
            if uploading, let job = printer.hostJob {
                Text("\(Int((job.fraction * 100).rounded(.down)))%").foregroundStyle(.secondary).monospacedDigit()
            } else if queue.analyzing.contains(item.id) {
                ProgressView().controlSize(.mini)
            } else {
                Text(duration(item.estimatedSeconds)).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .tag(SidebarItem.queued(item.id))
        .contextMenu {
            if onCard {
                Button("Print…") { confirmQueuePrint(item) }
                    .disabled(!printer.canPrintFromQueue)
            } else {
                Button("Put on Card and Print…") { confirmQueuePrint(item) }
                    .disabled(!printer.canPrintFromQueue)
                Button("Put on Card…") { confirmQueueUploadOnly(item) }
                    .disabled(!printer.canPrintFromQueue)
            }
            Button("Show in Print Queue") { showInQueue(item.id) }
            Divider()
            QueueMoveMenu(item: item)
            Divider()
            Button("Remove from Queue", role: .destructive) { queue.remove(item.id) }
                .disabled(uploading)
        }
    }

    /// Card-only files in their own scroll area, so a full card doesn't push the
    /// sections below out of sight.
    private func sdFileList(_ files: [SDFile]) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(files) { file in
                    let isSelected = selection == .sdFile(file.id) || sdMulti.contains(file.id)
                    HStack(spacing: 8) {
                        Image(systemName: file.isSystemFile ? "eye.slash" : "doc").foregroundStyle(isSelected ? Color.white : .secondary)
                        Text(file.displayName).lineLimit(1).truncationMode(.middle)
                            .opacity(file.isSystemFile && !isSelected ? 0.6 : 1)
                        Spacer()
                        Text(sdDetail(file))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.8) : .secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? Color.white : .primary)
                    .padding(.horizontal, 8)
                    .frame(height: Self.sdRowHeight)
                    .background(isSelected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 5))
                    .contentShape(Rectangle())
                    .onTapGesture { tapSDFile(file) }
                    .contextMenu {
                        let targets = sdTargets(for: file)
                        Button("Print…") { confirmSDPrint(file) }
                            .disabled(!printer.canMove || targets.count > 1)
                        Divider()
                        Button(targets.count > 1 ? "Delete \(targets.count) Files…" : "Delete…", role: .destructive) {
                            confirmSDDelete(targets)
                        }
                        .disabled(!printer.canManageSDFiles)
                    }
                    .help(file.displayName + (file.date.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? " · date unknown"))
                }
            }
        }
        .scrollIndicators(.visible)
        .frame(height: Self.sdRowHeight * CGFloat(min(files.count, Self.sdVisibleRows)) + 2)
        .onDeleteCommand {
            let targets = files.filter { selection == .sdFile($0.id) || sdMulti.contains($0.id) }
            if !targets.isEmpty { confirmSDDelete(targets) }
        }
    }

    /// "Dec 3 · 2.1 MB": the date when known (this year without the year), then the size.
    private func sdDetail(_ file: SDFile) -> String {
        var bits: [String] = []
        if let d = file.date {
            let sameYear = Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year)
            bits.append(sameYear ? d.formatted(.dateTime.month(.abbreviated).day())
                                 : d.formatted(.dateTime.month(.abbreviated).day().year()))
        }
        if let size = file.size {
            bits.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
        }
        return bits.joined(separator: " · ")
    }

    /// Click selects one file; ⌘-click adds or removes; ⇧-click adds the range.
    private func tapSDFile(_ file: SDFile) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if case .sdFile(let current) = selection, current != file.id { sdMulti.insert(current) }
            if sdMulti.contains(file.id) { sdMulti.remove(file.id) } else { sdMulti.insert(file.id) }
            selection = .sdFile(file.id)
        } else if flags.contains(.shift), case .sdFile(let current) = selection,
                  let a = printer.cardListFiles.firstIndex(where: { $0.id == current }),
                  let b = printer.cardListFiles.firstIndex(where: { $0.id == file.id }) {
            for f in printer.cardListFiles[min(a, b)...max(a, b)] { sdMulti.insert(f.id) }
            selection = .sdFile(file.id)
        } else {
            sdMulti = []
            selection = .sdFile(file.id)
        }
    }

    /// The files a right-click acts on: all selected ones if the clicked file is among them.
    private func sdTargets(for file: SDFile) -> [SDFile] {
        let picked = printer.cardListFiles.filter { selection == .sdFile($0.id) || sdMulti.contains($0.id) }
        return picked.contains(file) ? picked : [file]
    }

    private func confirmSDDelete(_ files: [SDFile]) {
        guard printer.canManageSDFiles else { return }
        let names = files.prefix(5).map(\.displayName).joined(separator: ", ") + (files.count > 5 ? " and \(files.count - 5) more" : "")
        pending = .init(
            title: files.count == 1 ? "Delete \(files[0].displayName) from the SD card?" : "Delete \(files.count) files from the SD card?",
            message: "\(files.count == 1 ? "" : names + ". ")This removes \(files.count == 1 ? "it" : "them") from the printer's card for good. It can't be undone.",
            button: "Delete", destructive: true) {
                printer.deleteSDFiles(files)
                sdMulti = []
                if case .sdFile(let id) = selection, files.contains(where: { $0.id == id }) { selection = nil }
            }
    }

    // MARK: Now printing

    private var nowPrintingCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let job = printer.hostJob, job.isActive {
                HostJobBanner(job: job)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            HStack(alignment: .firstTextBaseline) {
                Text(cardTitle).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                if let p = printer.progress, printer.jobActive || printer.finished {
                    Text("\(Int((p * 100).rounded(.down)))%").font(.headline).monospacedDigit()
                }
            }
            Text(cardSubtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            if let p = printer.progress, printer.jobActive || printer.finished {
                ProgressView(value: p).tint(.accentColor)
            }
            HStack(spacing: 6) {
                if printer.jobActive {
                    if printer.isPaused {
                        Button { printer.resumePrint() } label: { Label("Resume", systemImage: "play.fill") }
                    } else {
                        Button { printer.pausePrint() } label: { Label("Pause", systemImage: "pause.fill") }
                    }
                    Button(role: .destructive) {
                        pending = .init(
                            title: "Stop this print?",
                            message: "Aborts the print. It can't be resumed. Heaters stay on until you cool down.",
                            button: "Stop print", destructive: true) { printer.stopPrint() }
                    } label: { Label("Stop", systemImage: "stop.fill") }
                } else {
                    Button { printSelection() } label: { Label("Print", systemImage: "play.fill") }
                        .buttonStyle(ControlButtonStyle(kind: .primary))
                        .disabled(!canPrintSelection)
                    if case .queued(let id) = selection, let item = queue.item(id), printer.cardFile(for: item) == nil {
                        Button { confirmQueueUploadOnly(item) } label: { Label("Put on Card", systemImage: "sdcard") }
                            .disabled(!canPrintSelection)
                            .help("Copy it to the printer's SD card without starting it")
                    }
                    if selection == nil {
                        Text("Select a file below").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .controlSize(.small)
            .disabled(!printer.canControl)
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    private var cardTitle: String {
        if printer.jobActive || printer.finished {
            return printer.file.map { ($0.name as NSString).deletingPathExtension } ?? "SD card print"
        }
        if let name = selectedName { return name }
        return printer.canControl ? "Ready to print" : "Printer not connected"
    }

    private var cardSubtitle: String {
        if printer.finished {
            var t = "Finished"
            if let at = printer.finishedAt { t += " at \(at.formatted(date: .omitted, time: .shortened))" }
            if let total = printer.totalPrintSeconds { t += " · took \(duration(total))" }
            return t
        }
        if printer.isPaused { return "Paused · layer \(printer.layerText)" }
        if printer.isPrinting {
            var t = "Layer \(printer.layerText)"
            if let rem = printer.remainingSeconds { t += " · \(duration(rem)) left" }
            if let at = printer.finishTime { t += " · done \(at.formatted(date: .omitted, time: .shortened))" }
            return t
        }
        if !printer.canControl { return "Connect below to print" }
        if case .queued(let id) = selection, let item = queue.item(id) {
            return [printer.cardFile(for: item) != nil ? "On the card" : "Not on the card yet",
                    item.layers.map { "\($0) layers" }, item.estimatedSeconds.map { duration($0) }]
                .compactMap { $0 }.joined(separator: " · ")
        }
        if case .sdFile = selection { return "On the SD card, not in the queue" }
        return printer.queueBlockReason ?? "Idle"
    }

    private var selectedName: String? {
        switch selection {
        case .queued(let id): return queue.item(id)?.name
        case .sdFile(let id): return printer.sdFiles.first { $0.id == id }?.displayName
        case nil: return nil
        }
    }

    private var canPrintSelection: Bool {
        switch selection {
        case .queued(let id): return printer.canPrintFromQueue && queue.item(id) != nil
        case .sdFile(let id): return printer.canMove && printer.sdFiles.contains { $0.id == id }
        case nil: return false
        }
    }

    private func printSelection() {
        switch selection {
        case .queued(let id): if let item = queue.item(id) { confirmQueuePrint(item) }
        case .sdFile(let id): if let file = printer.sdFiles.first(where: { $0.id == id }) { confirmSDPrint(file) }
        case nil: break
        }
    }

    private func confirmSDPrint(_ file: SDFile) {
        pending = .init(
            title: "Start printing \(file.displayName)?",
            message: "The printer will heat up and run the file's start G-code, including homing and leveling. Make sure the bed is clear.",
            button: "Start print") { printer.startPrint(file) }
    }

    private func confirmQueuePrint(_ item: QueueItem) {
        if let file = printer.cardFile(for: item) {
            pending = .init(
                title: "Print \(item.name)?",
                message: "It's already on the printer's SD card as \(file.name), so it starts right away. The printer will heat up and move. Make sure the bed is clear.",
                button: "Print") {
                    do {
                        try printer.printFromCard(item)
                    } catch {
                        errorText = error.localizedDescription
                    }
                }
            return
        }
        let time = item.bytes > 0 ? " Copying \(ByteCountFormatter.string(fromByteCount: Int64(item.bytes), countStyle: .file)) takes roughly \(duration(Double(item.bytes) * 0.7 / 3000))." : ""
        pending = .init(
            title: "Print \(item.name)?",
            message: "Junction writes the file to the printer's SD card, then starts it. The printer will heat up and move. Make sure the bed is clear.\(time)",
            button: "Put on card and print") {
                do {
                    try printer.startQueuePrint(item, method: .uploadAndPrint)
                } catch {
                    errorText = error.localizedDescription
                }
            }
    }

    private func confirmQueueUploadOnly(_ item: QueueItem) {
        let time = item.bytes > 0 ? " Copying \(ByteCountFormatter.string(fromByteCount: Int64(item.bytes), countStyle: .file)) takes roughly \(duration(Double(item.bytes) * 0.7 / 3000))." : ""
        pending = .init(
            title: "Put \(item.name) on the SD card?",
            message: "Junction writes the file to the printer's SD card without starting it. Nothing heats or moves.\(time)",
            button: "Put on card") {
                do {
                    try printer.startQueuePrint(item, method: .uploadOnly)
                } catch {
                    errorText = error.localizedDescription
                }
            }
    }

    private func showInQueue(_ id: UUID?) {
        if let id { queue.selection = id }
        openWindow(id: "queue")
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: Connection

    private var connectionPanel: some View {
        @Bindable var printer = printer
        return VStack(alignment: .leading, spacing: 0) {
            Divider()
            DisclosureGroup(isExpanded: $connectionExpanded) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Picker("Port", selection: $printer.selectedPort) {
                            if printer.ports.isEmpty { Text("No printer found").tag(String?.none) }
                            ForEach(printer.ports, id: \.self) { p in
                                Text(p.replacingOccurrences(of: "/dev/", with: "")).tag(String?.some(p))
                            }
                        }
                        .labelsHidden()
                        Button { printer.refreshPorts() } label: { Image(systemName: "arrow.clockwise") }
                            .help("Rescan USB ports")
                    }
                    HStack {
                        if printer.isConnectedOrTrying {
                            Button("Disconnect") { printer.disconnect() }
                        } else {
                            Button("Connect") { printer.connect() }
                                .disabled(printer.selectedPort == nil)
                        }
                        Spacer()
                    }
                    Toggle("Connect automatically", isOn: $printer.autoConnect)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                }
                .padding(.top, 8)
                .controlSize(.small)
            } label: {
                HStack(spacing: 8) {
                    Circle().fill(statusColor).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Ender 3 V2 3D Printer").font(.callout.weight(.medium))
                        Text(connectionSummary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { withAnimation { connectionExpanded.toggle() } }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .background(.bar)
        .sheet(isPresented: Binding(get: { whatsNewSince != nil }, set: { if !$0 { whatsNewSince = nil } })) {
            WhatsNewSheet(since: whatsNewSince ?? 0) { whatsNewSince = nil }
        }
        .onAppear {
            // First launch of a new build: What's New takes the place of the launch screen.
            guard !LaunchScreenState.checkedWhatsNew else { return }
            LaunchScreenState.checkedWhatsNew = true
            if GettingStarted.shouldShowAtLaunch() {
                // First launch ever: Getting Started instead of the splash and What's New.
                WhatsNew.markSeen()
                showSplash = false
                LaunchScreenState.hasShown = true
                showGettingStarted = true
            } else if WhatsNew.shouldShowAtLaunch() {
                let since = UserDefaults.standard.integer(forKey: WhatsNew.lastSeenKey)
                WhatsNew.markSeen()
                showSplash = false
                LaunchScreenState.hasShown = true
                whatsNewSince = since
            }
        }
        .sheet(isPresented: $showGettingStarted) {
            GettingStartedSheet { showGettingStarted = false }
        }
        .onAppear { OpenHandler.openWindow = openWindow }
        .onReceive(NotificationCenter.default.publisher(for: .junctionShowGettingStarted)) { _ in
            whatsNewSince = nil
            showGettingStarted = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .junctionShowWhatsNew)) { _ in
            whatsNewSince = WhatsNew.currentBuild - 1
        }
        .overlay {
            if showSplash {
                LaunchScreen { showSplash = false }
                    .ignoresSafeArea()
                    .onAppear { LaunchScreenState.hasShown = true }
            }
        }
    }

    private var connectionSummary: String {
        let port = printer.selectedPort?.replacingOccurrences(of: "/dev/cu.", with: "") ?? "no port"
        switch printer.connection {
        case .connected: return "Connected · \(port)"
        case .connecting: return "Connecting · \(port)"
        case .simulating: return "Simulating"
        case .reconnecting(let why): return "\(why) · reconnecting"
        case .failed(let why): return why
        case .disconnected: return "Not connected"
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button { showImporter = true } label: { Label("Open", systemImage: "doc.badge.plus") }
                .help("Open the G-code that's printing, to track layers and time")
                .labelStyle(.titleAndIcon)
            if printer.connection == .simulating {
                Button { printer.stopSimulation() } label: { Label("Stop Simulation", systemImage: "stop.circle") }
                    .labelStyle(.titleAndIcon)
            } else {
                Menu {
                    ForEach([60.0, 300.0, 1000.0], id: \.self) { speed in
                        Button("\(Int(speed))× speed") {
                            simSpeed = speed
                            printer.startSimulation(speed: speed)
                        }
                    }
                } label: {
                    Label(printer.isPrintingOnPrinter ? "Printer in use" : "Simulate", systemImage: "play.circle")
                } primaryAction: {
                    printer.startSimulation(speed: simSpeed)
                }
                .disabled(printer.file?.estimatedTotalSeconds == nil || printer.isPrintingOnPrinter)
                .help(printer.isPrintingOnPrinter ? "Printer in use" : "Play the loaded G-code back without a printer")
                .labelStyle(.titleAndIcon)
            }
            Button { openWindow(id: "control") } label: { Label("Control", systemImage: "slider.horizontal.3") }
                .disabled(printer.connection != .connected)
                .help("Home, move, heat, extrude, tune and level (⌘K)")
                .labelStyle(.titleAndIcon)
            Button { openWindow(id: "slice") } label: { Label("Slice", systemImage: "square.stack.3d.up") }
                .help("Slice an STL, 3MF or OBJ model and add it to the queue (⇧⌘S)")
                .labelStyle(.titleAndIcon)
            Button { openWindow(id: "queue") } label: { Label("Print Queue", systemImage: "list.number") }
                .help("Prints waiting to go (⌘J)")
                .labelStyle(.titleAndIcon)
            Button { openWindow(id: "history") } label: { Label("History", systemImage: "clock.arrow.circlepath") }
                .help("Every print so far, with times and filament; print one again (⌘Y)")
                .labelStyle(.titleAndIcon)
            Button { openWindow(id: "console") } label: { Label("Console", systemImage: "terminal") }
                .help("Everything sent to and received from the printer (⇧⌘K)")
                .labelStyle(.titleAndIcon)
        }
    }

    // MARK: - Main

    private var main: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if printer.connection == .simulating {
                    TipCard(.simulate)
                } else {
                    TipCard(.gettingStarted)
                }
                PowerWarningBanner()
                if printer.finished {
                    Label(finishedBanner, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.title3.weight(.semibold))
                }
                if !printer.fileMatchesPrint, let f = printer.file, let total = printer.sdTotal {
                    Label("The loaded file (\(f.totalBytes.formatted()) bytes) doesn't match the print on the SD card (\(total.formatted()) bytes). Load the same .gcode you copied to the card.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout)
                } else if printer.fileFollowsApproximately {
                    Label("The copy on the SD card isn't exactly the size Junction expected, so the layer, time and print view follow it by progress and can be slightly off.",
                          systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }

                HStack(alignment: .center, spacing: 24) {
                    ProgressRing(progress: printer.progress ?? 0, label: printer.statusText)
                        .frame(width: 190, height: 190)

                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                        GridRow {
                            StatTile(title: "Layer", value: printer.layerText, systemImage: "square.stack.3d.up")
                            StatTile(title: "Remaining", value: printer.finished ? "Done" : duration(printer.remainingSeconds), systemImage: "hourglass")
                            StatTile(title: printer.finished ? "Finished at" : "Finishes at",
                                     value: (printer.finished ? printer.finishedAt : printer.finishTime)
                                        .map { $0.formatted(date: .omitted, time: .shortened) } ?? "—",
                                     systemImage: "flag.checkered")
                            StatTile(title: "Started at",
                                     value: printer.startedAt.map { $0.formatted(date: .omitted, time: .shortened) } ?? "—",
                                     systemImage: "clock",
                                     detail: startedDetail)
                        }
                        GridRow {
                            TemperatureTile(name: "Nozzle", current: printer.nozzleTemp, target: printer.nozzleTarget, hot: HeatColor.nozzleHot)
                            TemperatureTile(name: "Bed", current: printer.bedTemp, target: printer.bedTarget, hot: HeatColor.bedHot)
                            StatTile(title: "Filament used", value: filamentUsedText, systemImage: "scribble.variable")
                            StatTile(title: "Pace vs. slicer", value: paceText, systemImage: "speedometer")
                        }
                    }
                }

                PrintPreviewCard()
            }
            .padding(24)
        }
    }

    // MARK: - Helpers

    private var statusColor: Color {
        switch printer.connection {
        case .connected: return .green
        case .connecting: return .yellow
        case .simulating: return .purple
        case .reconnecting: return .orange
        case .failed: return .red
        case .disconnected: return .gray
        }
    }

    private var filamentUsedText: String {
        guard let mm = printer.filamentUsedMM, let file = printer.file else { return "—" }
        if let g = printer.filamentUsedG, let total = file.totalFilamentG {
            return String(format: "%.1f / %.1f g", g, total)
        }
        return String(format: "%.2f / %.2f m", mm / 1000, file.totalFilamentMM / 1000)
    }

    private var finishedBanner: String {
        var text = "Print finished"
        if let at = printer.finishedAt { text += " at \(at.formatted(date: .omitted, time: .shortened))" }
        if let total = printer.totalPrintSeconds { text += " · took \(duration(total))" }
        return text
    }

    /// "1h 12m ago" while printing, "took 1h 51m" when done; "about" when the start was worked out.
    private var startedDetail: String? {
        let secs = printer.finished ? printer.totalPrintSeconds : printer.elapsedSeconds
        guard let secs else { return nil }
        let approx = printer.measuredStart == nil ? "about " : ""
        return printer.finished ? "took \(approx)\(duration(secs))" : "\(approx)\(duration(secs)) ago"
    }

    private var paceText: String {
        // Pace needs a matching file and some real progress to compare against.
        guard printer.connection == .connected, printer.isPrinting, printer.snapshot != nil else { return "—" }
        let f = printer.speedFactor
        if abs(f - 1) < 0.02 { return "On estimate" }
        return String(format: "%.0f%% %@", abs(f - 1) * 100, f > 1 ? "slower" : "faster")
    }
}

/// Nozzle or bed temperature; click for the temperature history.
struct TemperatureTile: View {
    @Environment(PrinterModel.self) private var printer
    let name: String
    let current: Double?
    let target: Double?
    /// The temperature that counts as fully hot for this heater (red).
    let hot: Double
    @State private var showChart = false

    private var heat: Double { HeatColor.fraction(current, hot: hot) }

    var body: some View {
        Button { showChart.toggle() } label: {
            VStack(alignment: .leading, spacing: 6) {
                Label(name, systemImage: "thermometer.medium")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(current.map { String(format: "%.1f°", $0) } ?? "—")
                        .font(.title3.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(current == nil ? Color.secondary : HeatColor.color(heat))
                    if let target, target > 0 {
                        Text(String(format: "/ %.0f°", target)).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            .frame(minWidth: 130, maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            .background(HeatColor.tileGradient(current == nil ? nil : heat), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(HeatColor.color(heat).opacity(current == nil ? 0 : 0.35), lineWidth: 1))
            .animation(.easeInOut(duration: 0.8), value: heat)
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .help("Show temperature history")
        .popover(isPresented: $showChart, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Temperatures, last 15 minutes").font(.headline)
                Chart(printer.tempHistory) { s in
                    LineMark(x: .value("Time", s.time), y: .value("°C", s.nozzle), series: .value("Heater", "Nozzle"))
                        .foregroundStyle(.orange)
                    LineMark(x: .value("Time", s.time), y: .value("°C", s.bed), series: .value("Heater", "Bed"))
                        .foregroundStyle(.blue)
                }
                .chartYScale(domain: 0...260)
                .chartPlotStyle { plot in
                    plot.background(
                        LinearGradient(stops: HeatColor.stops.map { .init(color: $0.color.opacity(0.18), location: $0.at) },
                                       startPoint: .bottom, endPoint: .top))
                }
                .frame(width: 420, height: 180)
                HStack(spacing: 14) {
                    Label("Nozzle", systemImage: "circle.fill").foregroundStyle(.orange)
                    Label("Bed", systemImage: "circle.fill").foregroundStyle(.blue)
                }
                .font(.caption)
            }
            .padding(14)
        }
    }
}

func duration(_ seconds: Double?) -> String {
    guard let seconds, seconds.isFinite else { return "—" }
    let t = Int(seconds.rounded())
    let h = t / 3600, m = (t % 3600) / 60, s = t % 60
    if h > 0 { return "\(h)h \(m)m" }
    if m > 0 { return "\(m)m \(s)s" }
    return "\(s)s"
}

struct ProgressRing: View {
    let progress: Double
    let label: String

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 16)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.4), value: progress)
            VStack(spacing: 4) {
                Text("\(Int((progress * 100).rounded(.down)))%")
                    .font(.system(size: 46, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(label).font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(8)
    }
}

struct StatTile: View {
    let title: String
    let value: String
    let systemImage: String
    var detail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: systemImage)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let detail {
                Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
        }
        .frame(minWidth: 130, maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}



/// Colours that warm with temperature: cool blue near room temperature, through amber
/// and orange, to red when the heater is fully hot.
enum HeatColor {
    static let ambient = 25.0
    static let nozzleHot = 220.0
    static let bedHot = 65.0

    static let stops: [(at: Double, color: Color)] = [
        (0.0, Color(red: 0.27, green: 0.55, blue: 0.96)),
        (0.3, Color(red: 0.40, green: 0.62, blue: 0.90)),
        (0.55, Color(red: 1.00, green: 0.66, blue: 0.18)),
        (0.8, Color(red: 1.00, green: 0.45, blue: 0.10)),
        (1.0, Color(red: 0.93, green: 0.18, blue: 0.14)),
    ]

    static func fraction(_ temp: Double?, hot: Double) -> Double {
        guard let temp else { return 0 }
        return min(1, max(0, (temp - ambient) / (hot - ambient)))
    }

    static func color(_ f: Double) -> Color {
        guard let upper = stops.firstIndex(where: { $0.at >= f }), upper > 0 else { return stops[0].color }
        let a = stops[upper - 1], b = stops[upper]
        let t = (f - a.at) / (b.at - a.at)
        return mix(a.color, b.color, t)
    }

    /// A soft diagonal wash in the heat colour; plain when there's no reading.
    static func tileGradient(_ f: Double?) -> LinearGradient {
        guard let f else { return LinearGradient(colors: [.clear], startPoint: .top, endPoint: .bottom) }
        let c = color(f)
        return LinearGradient(colors: [c.opacity(0.10 + 0.30 * f), c.opacity(0.04 + 0.10 * f)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private static func mix(_ a: Color, _ b: Color, _ t: Double) -> Color {
        let ca = NSColor(a).usingColorSpace(.sRGB) ?? .gray
        let cb = NSColor(b).usingColorSpace(.sRGB) ?? .gray
        return Color(red: ca.redComponent + (cb.redComponent - ca.redComponent) * t,
                     green: ca.greenComponent + (cb.greenComponent - ca.greenComponent) * t,
                     blue: ca.blueComponent + (cb.blueComponent - ca.blueComponent) * t)
    }
}

/// Shown in the main and Control windows when the printer's power looks off.
struct PowerWarningBanner: View {
    @Environment(PrinterModel.self) private var printer

    var body: some View {
        if let warning = printer.powerWarning {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "powerplug.fill").font(.title2).foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Printer power looks off").font(.headline)
                    Text(warning).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button("Dismiss") { printer.powerWarning = nil }
            }
            .padding(12)
            .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.red.opacity(0.35)))
        }
    }
}
