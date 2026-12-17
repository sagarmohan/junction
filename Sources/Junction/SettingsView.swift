import SwiftUI
import AppKit

/// Junction → Settings… (⌘,): the less-used options.
struct SettingsView: View {
    @Environment(PrinterModel.self) private var printer
    @Environment(\.openWindow) private var openWindow
    @AppStorage("simSpeed") private var simSpeed: Double = 60
    @AppStorage("deleteSDAfterPrint") private var deleteSDAfterPrint = true
    @AppStorage("moveFinishedToDone") private var moveFinishedToDone = true
    @AppStorage("showLaunchScreen") private var showLaunchScreen = true
    @AppStorage("tips.allHidden") private var tipsHidden = false
    @AppStorage("doneFolderPath") private var doneFolderPath = ""

    @AppStorage(SettingsTab.storageKey) private var tab: SettingsTab = .general

    var body: some View {
        TabView(selection: $tab) {
            general
                .settingsPane(height: 340)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            printerPane
                .settingsPane(height: 420)
                .tabItem { Label("Printer", systemImage: "printer") }
                .tag(SettingsTab.printer)
            queuePane
                .settingsPane(height: 380)
                .tabItem { Label("Print Queue", systemImage: "list.bullet.rectangle") }
                .tag(SettingsTab.queue)
            Form { SlicerSetupSection() }
                .settingsPane(height: 560)
                .tabItem { Label("Slicer", systemImage: "square.stack.3d.up") }
                .tag(SettingsTab.slicer)
            claudePane
                .settingsPane(height: 470)
                .tabItem { Label("Claude", systemImage: "sparkles") }
                .tag(SettingsTab.claude)
            if Marketplace.isAvailable {
                Form { MarketplaceSettingsSection() }
                    .settingsPane(height: 340)
                    .tabItem { Label("Marketplace", systemImage: "bag") }
                    .tag(SettingsTab.marketplace)
            }
        }
    }

    // MARK: Panes

    private var general: some View {
        Form {
            Section("Appearance") {
                Toggle("Show the launch screen", isOn: $showLaunchScreen)
                Toggle("Show tips", isOn: Binding(get: { !tipsHidden }, set: { tipsHidden = !$0 }))
                Button("Show All Tips Again") { Tips.resetAll() }
            }
            Section {
                Picker("Default speed", selection: $simSpeed) {
                    Text("60×").tag(60.0)
                    Text("300×").tag(300.0)
                    Text("1000×").tag(1000.0)
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Simulation")
            } footer: {
                Text("How fast Simulate plays a file back when no printer is printing.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var printerPane: some View {
        @Bindable var printer = printer
        return Form {
            Section("Connection") {
                Toggle("Connect at launch and reconnect automatically", isOn: $printer.autoConnect)
            }
            Section("SD card") {
                Toggle(isOn: $deleteSDAfterPrint) {
                    Text("Delete files from the SD card after they print")
                    Text("Only files Junction started or uploaded, and only when the print finishes. Stopped or failed prints are kept.")
                }
            }
            Section {
                LabeledContent("Sliced files folder") {
                    Text(printer.matchFolder.path(percentEncoded: false))
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    if printer.watchFolder != nil {
                        Button("Default") { printer.watchFolder = nil }
                    }
                    Button("Choose…") { chooseWatchFolder() }
                    Button("Show in Finder") {
                        let dir = printer.matchFolder
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([dir])
                    }
                }
            } header: {
                Text("Matching G-code")
            } footer: {
                Text("When a print is running from the SD card, Junction loads the file in this folder whose size matches it, to track layers and time. Junction's own folder is the default, and Junction's slicer saves there; export from another slicer there too, or choose the folder you already use.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var queuePane: some View {
        Form {
            Section {
                Toggle("Put the next file on the card when a print finishes", isOn: Binding(
                    get: { PrintQueue.shared.autoUploadNext },
                    set: { PrintQueue.shared.autoUploadNext = $0 }))
                LabeledContent("Queue folder") {
                    Text(PrintQueue.queueDir.path(percentEncoded: false))
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([PrintQueue.queueDir])
                    }
                }
            } header: {
                Text("Print queue")
            } footer: {
                Text("The queue folder keeps queued prints, including files Claude sends.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Move finished prints to the done folder", isOn: $moveFinishedToDone)
                Group {
                    LabeledContent("Done folder") {
                        Text(PrintHistory.doneDir.path(percentEncoded: false))
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Spacer()
                        if !doneFolderPath.isEmpty {
                            Button("Default") { FolderAccess.save(nil, key: "doneFolderPath") }
                        }
                        Button("Choose…") { chooseDoneFolder() }
                        Button("Show in Finder") {
                            let dir = PrintHistory.doneDir
                            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                            NSWorkspace.shared.activateFileViewerSelecting([dir])
                        }
                    }
                }
                .disabled(!moveFinishedToDone)
            } header: {
                Text("When a print finishes")
            } footer: {
                Text("A finished queue print leaves the Print Queue and its G-code moves to the done folder. Print History can put it back.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var claudePane: some View {
        Form {
            Section {
                LabeledContent("Connection") {
                    HStack {
                        ClaudeConnectionStatus()
                        Button("Set Up…") {
                            openWindow(id: "claude-setup")
                            NSApp.activate(ignoringOtherApps: true)
                        }
                    }
                }
            } header: {
                Text("Claude")
            } footer: {
                Text("Connect Claude (or Muse Code) so it can add G-code to your Print Queue. It can never start a print; only you can.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            InboxFolderSection()
        }
    }

    private func chooseWatchFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Folder"
        panel.message = "Choose the folder you export sliced G-code to."
        try? FileManager.default.createDirectory(at: printer.matchFolder, withIntermediateDirectories: true)
        panel.directoryURL = printer.matchFolder
        if panel.runModal() == .OK, let url = panel.url {
            printer.watchFolder = url
        }
    }

    private func chooseDoneFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Folder"
        panel.message = "Choose where finished prints' G-code should go."
        panel.directoryURL = PrintHistory.doneDir
        if panel.runModal() == .OK, let url = panel.url {
            FolderAccess.save(url, key: "doneFolderPath")
        }
    }
}

/// The Settings window's tabs. Stored so it reopens on the last tab, and so other windows
/// (Slice's "change in Settings") can open it on the right one.
enum SettingsTab: String {
    case general, printer, queue, slicer, claude, marketplace
    static let storageKey = "settings.tab"

    /// Opens Settings on this tab.
    func select() {
        UserDefaults.standard.set(rawValue, forKey: Self.storageKey)
    }
}

private extension View {
    /// Every pane is the same width and a fixed, modest height; a grouped Form scrolls
    /// when its content is taller, so nothing is cut off on any display.
    func settingsPane(height: CGFloat) -> some View {
        formStyle(.grouped)
            .frame(width: 560, height: height)
    }
}

/// Settings › Claude: a synced folder where cloud agents (like the Muse app, through its
/// Dropbox connector) save G-code for the Print Queue.
struct InboxFolderSection: View {
    @State private var queue = PrintQueue.shared

    var body: some View {
        Section {
            LabeledContent("Inbox folder") {
                Text(queue.inboxFolder?.path(percentEncoded: false) ?? "Off")
                    .lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(.secondary)
            }
            TextField("Mark files as from", text: Binding(
                get: { queue.inboxFolderSource },
                set: { queue.inboxFolderSource = $0 }), prompt: Text("Muse"))
            HStack {
                Spacer()
                if let folder = queue.inboxFolder {
                    Button("Turn Off") { queue.inboxFolder = nil }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                }
                Button("Choose…") { choose() }
            }
        } header: {
            Text("Inbox folder (Muse app and other cloud agents)")
        } footer: {
            Text("Agents that run in the cloud, like the Muse app, can't reach Junction directly. Ask them to save G-code to a Dropbox folder (for example \"Junction Inbox\") that syncs to this Mac, and choose that folder here. New .gcode files join the Print Queue within a few seconds and move to \"\(PrintQueue.addedSubfolder)\" inside it. Nothing prints until you press Print.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Folder"
        panel.message = "Choose the synced folder your agent saves G-code to, such as Dropbox › Junction Inbox."
        let cloud = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/CloudStorage")
        panel.directoryURL = queue.inboxFolder ?? (FileManager.default.fileExists(atPath: cloud.path) ? cloud : nil)
        if panel.runModal() == .OK, let url = panel.url {
            queue.inboxFolder = url
        }
    }
}
