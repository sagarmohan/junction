import SwiftUI
import AppKit

/// A terminal-style console: everything sent to and received from the printer, in green
/// on black, with a command prompt. Commands that can move or heat the printer ask first.
struct ConsoleView: View {
    @Environment(PrinterModel.self) private var printer
    @State private var command = ""
    @State private var pending: ControlPanelView.PendingAction?
    @FocusState private var promptFocused: Bool

    private static let green = Color(red: 0.20, green: 1.00, blue: 0.40)
    private static let dimGreen = Color(red: 0.12, green: 0.62, blue: 0.26)
    private static let font = Font.system(size: 12, design: .monospaced)

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(printer.consoleLines.enumerated()), id: \.offset) { i, line in
                            row(line).id(i)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .textSelection(.enabled)
                }
                .onChange(of: printer.consoleLines.count) {
                    proxy.scrollTo(printer.consoleLines.count - 1, anchor: .bottom)
                }
                .onAppear { proxy.scrollTo(printer.consoleLines.count - 1, anchor: .bottom) }
            }
            Rectangle().fill(ConsoleView.dimGreen.opacity(0.5)).frame(height: 1)
            HStack(spacing: 6) {
                Text(">").foregroundStyle(ConsoleView.green)
                TextField("", text: $command, prompt: Text(printer.canControl ? "G-code, e.g. M114" : "Not connected").foregroundStyle(ConsoleView.dimGreen))
                    .textFieldStyle(.plain)
                    .foregroundStyle(ConsoleView.green)
                    .focused($promptFocused)
                    .onSubmit(submit)
                    .disabled(!printer.canControl)
            }
            .font(ConsoleView.font)
            .padding(10)
        }
        .background(Color.black)
        .frame(minWidth: 560, minHeight: 360)
        .onAppear { promptFocused = true }
        .confirmationDialog(pending?.title ?? "",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            presenting: pending) { p in
            Button(p.button) { p.action() }
            Button("Cancel", role: .cancel) {}
        } message: { p in
            Text(p.message)
        }
    }

    private func row(_ line: String) -> some View {
        let sent = line.hasPrefix("→ ")
        return Text(sent ? "> " + line.dropFirst(2) : line)
            .font(ConsoleView.font)
            .foregroundStyle(sent ? ConsoleView.dimGreen : ConsoleView.green)
    }

    private func submit() {
        let c = command.trimmingCharacters(in: .whitespaces)
        guard !c.isEmpty else { return }
        if PrinterModel.isReadOnly(c) {
            printer.sendCustom(c)
            command = ""
        } else {
            pending = .init(
                title: "Send \(c)?",
                message: printer.isPrinting
                    ? "A print is running. This command may move, heat or change the printer while it prints."
                    : "This command may move, heat or change the printer.",
                button: "Send") {
                    printer.sendCustom(c)
                    command = ""
                }
        }
    }
}

/// Opens the Console window.
struct OpenConsoleButton: View {
    @Environment(\.openWindow) private var openWindow
    var withShortcut = false

    var body: some View {
        let button = Button {
            openWindow(id: "console")
            NSApp.activate(ignoringOtherApps: true)
        } label: {
            Label("Console", systemImage: "terminal")
        }
        if withShortcut {
            button.keyboardShortcut("k", modifiers: [.command, .shift])
        } else {
            button
        }
    }
}
