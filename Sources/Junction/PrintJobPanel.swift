import SwiftUI

/// Print controls in the main window: the SD card's files, and start, pause, resume and
/// stop. Starting and stopping ask for confirmation.
struct PrintJobPanel: View {
    @Environment(PrinterModel.self) private var printer
    @State private var selectedFile: SDFile.ID?
    @State private var pending: ControlPanelView.PendingAction?

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
            if let job = printer.hostJob {
                HostJobBanner(job: job)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            QueueSummaryRow()
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    List(printer.sdFiles, selection: $selectedFile) { file in
                        HStack {
                            Text(file.displayName).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            if let size = file.size {
                                Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                                    .foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                    .frame(minHeight: 110, maxHeight: 160)
                    .overlay {
                        if printer.sdFiles.isEmpty {
                            Text(printer.canControl ? "Press Refresh to list the SD card." : "Connect to the printer to see the SD card.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Button("Refresh") { printer.listSDFiles() }
                            .disabled(!printer.canControl)
                        Button("Mount card") { printer.mountSDCard() }
                            .disabled(!printer.canMove)
                            .help("Re-initialise the SD card (M21), e.g. after swapping cards")
                    }
                    .controlSize(.small)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(jobStatus).font(.callout.weight(.medium))
                    Button {
                        guard let file = printer.sdFiles.first(where: { $0.id == selectedFile }) else { return }
                        pending = .init(
                            title: "Start printing \(file.displayName)?",
                            message: "The printer will heat up and run the file's start G-code, including homing and leveling. Make sure the bed is clear.",
                            button: "Start print") { printer.startPrint(file) }
                    } label: {
                        Label("Start print", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    .disabled(!printer.canMove || selectedFile == nil)
                    Button { printer.pausePrint() } label: {
                        Label("Pause", systemImage: "pause.fill").frame(maxWidth: .infinity)
                    }
                    .disabled(!printer.canControl || !printer.isPrinting)
                    Button { printer.resumePrint() } label: {
                        Label("Resume", systemImage: "playpause.fill").frame(maxWidth: .infinity)
                    }
                    .disabled(!printer.canControl || !printer.isPaused)
                    Button(role: .destructive) {
                        pending = .init(
                            title: "Stop this print?",
                            message: "Aborts the SD print (M524). It can't be resumed. Heaters stay on until you cool down.",
                            button: "Stop print", destructive: true) { printer.stopPrint() }
                    } label: {
                        Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity)
                    }
                    .disabled(!printer.canControl || !printer.jobActive)
                }
                .frame(width: 170)
            }
            }
            .padding(6)
        } label: {
            Label("Print", systemImage: "printer")
        }
        .confirmationDialog(pending?.title ?? "",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            presenting: pending) { p in
            Button(p.button, role: p.destructive ? .destructive : nil) { p.action() }
            Button("Cancel", role: .cancel) {}
        } message: { p in
            Text(p.message)
        }
        .onChange(of: printer.connection) {
            // List the card once a connection comes up (M20 is read-only).
            if printer.connection == .connected && printer.sdFiles.isEmpty {
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(3))
                    if printer.connection == .connected && printer.sdFiles.isEmpty { printer.listSDFiles() }
                }
            }
        }
    }

    private var jobStatus: String {
        if !printer.canControl { return "Not connected" }
        if printer.isPrinting { return "Printing" }
        if printer.isPaused { return "Paused" }
        if printer.finished { return "Finished" }
        return "Ready"
    }
}
