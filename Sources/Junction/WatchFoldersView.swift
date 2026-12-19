import SwiftUI
import AppKit

/// Settings › Watch Folders: folders other apps save prints into.
struct WatchFoldersPane: View {
    @State private var watch = WatchFolders.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            Section {
                if watch.folders.isEmpty {
                    Text("No watch folders yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(watch.folders) { folder in
                    WatchFolderRow(folder: folder)
                }
                if let error = watch.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
                HStack {
                    Button {
                        GuideWindow.open(.watchFolders, openWindow)
                    } label: {
                        Label("How It Works", systemImage: "questionmark.circle")
                    }
                    Spacer()
                    if !Distribution.isAppStore,
                       !watch.folders.contains(where: { $0.path == WatchFolders.suggestedInbox.path }) {
                        Button("Use Junction Inbox") { watch.addSuggestedInbox() }
                            .help("Makes a Junction Inbox folder in your home folder and watches it.")
                    }
                    Button("Add Folder…") { chooseFolder() }
                }
            } header: {
                Text("Watch folders")
            } footer: {
                Text("Any app that can save a file can send Junction a print: a slicer's export folder, your Downloads, an AI agent like the Muse app, or a Dropbox or iCloud folder. G-code joins the Print Queue and STL, 3MF and OBJ models open in Slice. Nothing prints until you press Print.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Picker("After Junction takes a file", selection: $watch.afterAdding) {
                    ForEach(WatchFolders.AfterAdding.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Open STL, 3MF and OBJ models in Slice", isOn: $watch.openModelsInSlice)
                Toggle("Notify me when a file is picked up", isOn: $watch.notify)
            } header: {
                Text("Handling files")
            } footer: {
                Text("Junction keeps its own copy, so moving the original is safe. Files it can't use move into “\(WatchFolders.failedSubfolder)” with a note saying why. Other kinds of file are left alone.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                if watch.recent.isEmpty {
                    Text("Nothing picked up yet.").foregroundStyle(.secondary)
                } else {
                    ForEach(watch.recent.prefix(10)) { WatchEventRow(event: $0) }
                }
            } header: {
                HStack {
                    Text("Recent")
                    Spacer()
                    if !watch.recent.isEmpty {
                        Button("Clear") { watch.clearRecent() }
                            .buttonStyle(.borderless).font(.caption)
                    }
                }
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Watch Folder"
        panel.message = "Choose the folder another app saves prints to. New Folder makes one."
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { watch.addFolder(url) }
    }
}

private struct WatchFolderRow: View {
    let folder: WatchFolder
    @State private var watch = WatchFolders.shared
    @State private var label = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Toggle(isOn: Binding(get: { folder.enabled }, set: { watch.setEnabled(folder.id, $0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(folder.name).fontWeight(.medium)
                        Text(folder.path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~"))
                            .font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                Spacer()
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([folder.url])
                } label: {
                    Label("Show", systemImage: "folder")
                }
                .help("Show in Finder")
                Button(role: .destructive) {
                    watch.removeFolder(folder.id)
                } label: {
                    Label("Remove", systemImage: "minus.circle")
                }
                .help("Stop watching this folder. Nothing in it is deleted.")
            }
            if watch.unreachable.contains(folder.id), folder.enabled {
                Label("Junction can't open this folder. It may have moved; remove it and add it again.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
            TextField("Label", text: $label, prompt: Text(folder.name))
                .onSubmit { watch.setLabel(folder.id, label) }
                .onChange(of: label) { _, new in watch.setLabel(folder.id, new) }
                .help("Queue items from this folder show “From” this label, for example Muse or PrusaSlicer.")
        }
        .padding(.vertical, 2)
        .onAppear { label = folder.label }
    }
}

private struct WatchEventRow: View {
    let event: WatchEvent

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.fileName).lineLimit(1).truncationMode(.middle)
                Text(event.detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(event.date, format: .relative(presentation: .named))
                .font(.caption).foregroundStyle(.secondary)
        }
        .help("From \(event.folder)")
    }

    private var icon: String {
        switch event.outcome {
        case .queued: "checkmark.circle.fill"
        case .sliceWindow: "square.stack.3d.up.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    private var color: Color {
        switch event.outcome {
        case .queued: .green
        case .sliceWindow: .blue
        case .failed: .orange
        }
    }
}
