import SwiftUI
import AppKit

/// Junction → Settings… (⌘,): the less-used options.
struct SettingsView: View {
    @Environment(PrinterModel.self) private var printer
    @Environment(\.openWindow) private var openWindow
    @AppStorage("simSpeed") private var simSpeed: Double = 60
    @AppStorage("deleteSDAfterPrint") private var deleteSDAfterPrint = true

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
                        Text(printer.watchFolder?.path(percentEncoded: false) ?? "None")
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Choose…") { chooseWatchFolder() }
                        if printer.watchFolder != nil {
                            Button("Clear") { printer.watchFolder = nil }
                        }
                    }
                }
            } header: {
                Text("Matching G-code")
            } footer: {
                Text("When a print is running from the SD card, Junction loads the file in this folder whose size matches it, to track layers and time.")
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
            } header: {
                Text("Print queue")
            } footer: {
                Text("Where queued prints are kept, including files Claude sends.")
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
        panel.allowsMultipleSelection = false
        panel.prompt = "Watch Folder"
        panel.message = "Choose the folder you export sliced G-code to."
        if let current = printer.watchFolder { panel.directoryURL = current }
        if panel.runModal() == .OK, let url = panel.url {
            printer.watchFolder = url
        }
    }
}
