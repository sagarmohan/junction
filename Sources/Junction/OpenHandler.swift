import Foundation
import AppKit
import SwiftUI

/// Opening a .gcode file with Junction (double-click, Open With, `open -a Junction`, or a
/// file dropped on the Dock icon) and `junction://queue?file=…` links both put the file in
/// the Print Queue. Any agent that can write G-code and open a file or link can hand a print
/// to Junction this way, with no setup. Nothing prints until the user presses Print.
///
/// Link format: `junction://queue?file=<path or file:// URL>[&name=…][&note=…][&source=…]`.
/// `~` is expanded. `source` labels the item ("From Muse"); it defaults to "Link".
@MainActor
enum OpenHandler {
    /// Set by the main window so a link can open the Print Queue window.
    static var openWindow: OpenWindowAction?

    static func handle(_ urls: [URL]) {
        var added: [QueueItem] = []
        var problems: [String] = []
        for url in urls {
            if url.isFileURL {
                if let item = PrintQueue.shared.add(url, source: "Finder") { added.append(item) }
                else { problems.append(PrintQueue.shared.lastError ?? "Couldn't add \(url.lastPathComponent).") }
            } else if url.scheme?.lowercased() == "junction" {
                switch queueLink(url) {
                case .success(let item): added.append(item)
                case .failure(let message): problems.append(message.text)
                }
            }
        }
        if let last = added.last { PrintQueue.shared.selection = last.id }
        NSApp.activate(ignoringOtherApps: true)
        if !added.isEmpty { openWindow?(id: "queue") }
        if !problems.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Junction couldn't add that to the Print Queue"
            alert.informativeText = problems.joined(separator: "\n")
            alert.runModal()
        }
    }

    struct Problem: Error { let text: String }

    private static func queueLink(_ url: URL) -> Result<QueueItem, Problem> {
        guard url.host?.lowercased() == "queue" else {
            return .failure(Problem(text: "Junction doesn't know the link \(url.absoluteString)."))
        }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? {
            query.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let raw = value("file") else {
            return .failure(Problem(text: "The link has no file. Use junction://queue?file=/path/to/print.gcode"))
        }
        let file: URL
        if raw.hasPrefix("file:"), let parsed = URL(string: raw), parsed.isFileURL {
            file = parsed
        } else {
            file = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
        }
        guard FileManager.default.fileExists(atPath: file.path) else {
            return .failure(Problem(text: "There's no file at \(file.path)."))
        }
        // The App Store build is sandboxed: a link alone doesn't let Junction read the file,
        // so the user confirms it in an Open panel, which grants access.
        let readable = FileManager.default.isReadableFile(atPath: file.path)
            && (try? FileHandle(forReadingFrom: file))?.readData(ofLength: 1) != nil
        let target = readable ? file : confirmAccess(file)
        guard let target else { return .failure(Problem(text: "Cancelled.")) }
        let source = String((value("source") ?? "Link").prefix(30))
        let name = value("name").map { String($0.prefix(120)) }
        let note = value("note").map { String($0.prefix(500)) }
        guard let item = PrintQueue.shared.add(target, name: name, note: note, source: source) else {
            return .failure(Problem(text: PrintQueue.shared.lastError ?? "Couldn't add \(file.lastPathComponent)."))
        }
        return .success(item)
    }

    private static func confirmAccess(_ file: URL) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = file.deletingLastPathComponent()
        panel.nameFieldStringValue = file.lastPathComponent
        panel.prompt = "Add to Queue"
        panel.message = "A link asked Junction to queue “\(file.lastPathComponent)”. Select it and press Add to Queue."
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url : nil
    }
}
