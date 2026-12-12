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

    var body: some View {
        @Bindable var printer = printer
        Form {
            Section("Printer") {
                Toggle("Connect at launch and reconnect automatically", isOn: $printer.autoConnect)
                Toggle(isOn: $deleteSDAfterPrint) {
                    Text("Delete files from the SD card after they print")
                    Text("Only files Junction started or uploaded, and only when the print finishes. Stopped or failed prints are kept.")
                }
            }
            Section {
                LabeledContent("Sliced files folder") {
                    HStack {
                        Text(printer.matchFolder.path(percentEncoded: false))
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Choose…") { chooseWatchFolder() }
                        if printer.watchFolder != nil {
                            Button("Default") { printer.watchFolder = nil }
                        }
                        Button("Show in Finder") {
                            let dir = printer.matchFolder
                            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                            NSWorkspace.shared.activateFileViewerSelecting([dir])
                        }
                    }
                }
            } header: {
                Text("Matching G-code")
            } footer: {
                Text("When a print is running from the SD card, Junction loads the file in this folder whose size matches it, to track layers and time. Junction's own folder is the default, and Junction's slicer saves there; export from another slicer there too, or choose the folder you already use.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Queue folder") {
                    HStack {
                        Text(PrintQueue.queueDir.path(percentEncoded: false))
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([PrintQueue.queueDir])
                        }
                    }
                }
                Toggle("Put the next file on the card when a print finishes", isOn: Binding(
                    get: { PrintQueue.shared.autoUploadNext },
                    set: { PrintQueue.shared.autoUploadNext = $0 }))
                Toggle("Move finished prints to the done folder", isOn: $moveFinishedToDone)
                LabeledContent("Done folder") {
                    HStack {
                        Text(PrintHistory.doneDir.path(percentEncoded: false))
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Choose…") { chooseDoneFolder() }
                        if !doneFolderPath.isEmpty {
                            Button("Default") { doneFolderPath = "" }
                        }
                        Button("Show in Finder") {
                            let dir = PrintHistory.doneDir
                            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                            NSWorkspace.shared.activateFileViewerSelecting([dir])
                        }
                    }
                }
                .disabled(!moveFinishedToDone)
            } header: {
                Text("Print queue")
            } footer: {
                Text("The queue folder keeps queued prints, including files Claude sends. When a queued print finishes, its G-code leaves the Print Queue and moves to the done folder; Print History can put it back.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Claude") {
                LabeledContent("Connection") {
                    HStack {
                        ClaudeConnectionStatus()
                        Button("Set Up…") {
                            openWindow(id: "claude-setup")
                            NSApp.activate(ignoringOtherApps: true)
                        }
                    }
                }
            }
            SlicerSetupSection()
            MarketplaceSettingsSection()
            Section("Appearance") {
                Toggle("Show the launch screen", isOn: $showLaunchScreen)
                Toggle("Show tips", isOn: Binding(get: { !tipsHidden }, set: { tipsHidden = !$0 }))
                Button("Show All Tips Again") { Tips.resetAll() }
            }
            Section("Simulation") {
                Picker("Default speed", selection: $simSpeed) {
                    Text("60×").tag(60.0)
                    Text("300×").tag(300.0)
                    Text("1000×").tag(1000.0)
                }
                .pickerStyle(.segmented)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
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
            doneFolderPath = url.path
        }
    }
}
