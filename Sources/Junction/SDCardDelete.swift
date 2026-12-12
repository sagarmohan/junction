import SwiftUI

extension PrinterModel {
    /// The card-only files the lists show: hidden ones too when "Show hidden files" is on.
    var cardListFiles: [SDFile] {
        showHiddenSDFiles ? cardOnlyFiles + sdHiddenFiles : cardOnlyFiles
    }
}

/// What Delete all would remove: the card-only files the list shows, and the hidden files
/// the Mac or Windows left on the card, offered with a checkbox.
struct SDDeleteAllRequest: Identifiable {
    let id = UUID()
    let files: [SDFile]
    let hidden: [SDFile]
}

/// The Delete all confirmation, with "Also delete N hidden files" (off by default).
struct SDDeleteAllSheet: View {
    @Environment(PrinterModel.self) private var printer
    @Environment(\.dismiss) private var dismiss
    let request: SDDeleteAllRequest
    var onDelete: () -> Void = {}
    @State private var includeHidden = false

    private var onlyHidden: Bool { request.files.isEmpty }
    private var count: Int { onlyHidden ? request.hidden.count : request.files.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "trash").font(.title).foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 6) {
                    Text(onlyHidden ? "Delete \(count) hidden file\(count == 1 ? "" : "s")?" : "Delete \(count) file\(count == 1 ? "" : "s")?")
                        .font(.headline)
                    Text(onlyHidden
                         ? "These are files the Mac or Windows left on the printer's card (Mac Trash, ._ files, Spotlight). They're removed for good. Empty folders may stay behind, because the printer can't delete folders."
                         : "This removes \(count == 1 ? "it" : "them") from the printer's SD card for good. It can't be undone.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !onlyHidden && !request.hidden.isEmpty {
                Toggle(isOn: $includeHidden) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Also delete \(request.hidden.count) hidden file\(request.hidden.count == 1 ? "" : "s") (Mac Trash, ._ files, Spotlight)")
                        Text("Empty folders may stay behind: the printer can delete files but not folders.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.checkbox)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Delete", role: .destructive) {
                    let files = onlyHidden ? request.hidden : request.files + (includeHidden ? request.hidden : [])
                    printer.deleteSDFiles(files)
                    onDelete()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!printer.canManageSDFiles)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

/// "Show hidden files" for the card list, with how many there are.
struct SDHiddenFilesToggle: View {
    @Environment(PrinterModel.self) private var printer

    var body: some View {
        @Bindable var printer = printer
        Toggle("Show hidden files" + (printer.sdHiddenFiles.isEmpty ? "" : " (\(printer.sdHiddenFiles.count))"),
               isOn: $printer.showHiddenSDFiles)
            .toggleStyle(.checkbox)
            .help("Files the Mac or Windows left on the card: Mac Trash, ._ files, Spotlight. Hidden by default.")
    }
}
