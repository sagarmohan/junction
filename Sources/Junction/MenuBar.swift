import SwiftUI
import AppKit

/// The menu bar title: percent and time left while printing.
struct MenuBarLabel: View {
    @Environment(PrinterModel.self) private var printer

    /// The Junction mark from the app bundle; a plain symbol when run with `swift run`.
    private static let icon: Image = {
        if let image = Bundle.main.image(forResource: "MenuBarIconTemplate") {
            image.isTemplate = true
            return Image(nsImage: image)
        }
        return Image(systemName: "cube")
    }()

    var body: some View {
        if let title = printer.menuBarTitle {
            Text("\(MenuBarLabel.icon) \(title)")
        } else {
            MenuBarLabel.icon
        }
    }
}

struct MenuBarPanel: View {
    @Environment(PrinterModel.self) private var printer
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(printer.statusText).font(.headline)
                Spacer()
                Text(printer.connection.label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if let name = printer.file?.name {
                Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            if let p = printer.progress {
                ProgressView(value: p) {
                    Text("\(Int((p * 100).rounded(.down)))%").monospacedDigit()
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                row("Layer", printer.layerText)
                if printer.finished {
                    row("Total time", duration(printer.totalPrintSeconds))
                    row("Finished at", printer.finishedAt.map { $0.formatted(date: .omitted, time: .shortened) } ?? "—")
                } else {
                    row("Remaining", duration(printer.remainingSeconds))
                    row("Finishes at", printer.finishTime.map { $0.formatted(date: .omitted, time: .shortened) } ?? "—")
                }
                row("Nozzle", temp(printer.nozzleTemp, printer.nozzleTarget))
                row("Bed", temp(printer.bedTemp, printer.bedTarget))
            }
            .font(.callout)
            Divider()
            Button("Open Junction") {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            Button("Control Panel…") {
                openWindow(id: "control")
                NSApp.activate(ignoringOtherApps: true)
            }
            Button("Print Queue…") {
                openWindow(id: "queue")
                NSApp.activate(ignoringOtherApps: true)
            }
            Button("About Junction") {
                openWindow(id: "about")
                NSApp.activate(ignoringOtherApps: true)
            }
            Button("Quit Junction") { NSApp.terminate(nil) }
        }
        .buttonStyle(.borderless)
        .padding(14)
        .frame(width: 270)
    }

    private func row(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
    }

    private func temp(_ cur: Double?, _ target: Double?) -> String {
        guard let cur else { return "—" }
        if let target, target > 0 { return String(format: "%.0f° / %.0f°", cur, target) }
        return String(format: "%.0f°", cur)
    }
}

extension PrinterModel {
    var statusText: String {
        if finished { return "Done" }
        if isPrinting { return connection == .simulating ? "Simulating" : "Printing" }
        if connection == .connected { return "Idle" }
        return "Not connected"
    }

    var layerText: String {
        guard let file, let snap = snapshot else { return "—" }
        return "\(max(snap.layer, 0)) / \(file.layerCount)"
    }

    var menuBarTitle: String? {
        if finished { return "Done" }
        guard isPrinting, let p = progress else { return nil }
        var title = "\(Int((p * 100).rounded(.down)))%"
        if let rem = remainingSeconds { title += " · \(duration(rem))" }
        return title
    }
}
