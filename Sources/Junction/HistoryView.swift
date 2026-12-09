import SwiftUI
import AppKit

/// Printer → Print History (⌘Y): every print that ran, newest first.
struct HistoryView: View {
    @State private var history = PrintHistory.shared
    @State private var selection: Set<PrintRecord.ID> = []
    @State private var search = ""
    @State private var notice: String?

    private var rows: [PrintRecord] {
        search.isEmpty ? history.records
            : history.records.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    private var selected: PrintRecord? {
        guard selection.count == 1, let id = selection.first else { return nil }
        return history.records.first { $0.id == id }
    }

    var body: some View {
        VStack(spacing: 0) {
            TipCard(.history)
                .padding([.horizontal, .top], 16)
            summary
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            Divider()
            if history.records.isEmpty {
                ContentUnavailableView("No prints yet",
                                       systemImage: "clock.arrow.circlepath",
                                       description: Text("Prints show up here when they finish, stop or fail while Junction is connected."))
                    .frame(maxHeight: .infinity)
            } else {
                table
            }
            if let notice {
                Divider()
                Text(notice).font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 8)
            }
        }
        .searchable(text: $search, placement: .toolbar, prompt: "Search prints")
        .toolbar {
            ToolbarItemGroup {
                Button { if let r = selected { reprint(r) } } label: {
                    Label("Print Again", systemImage: "arrow.counterclockwise")
                }
                .labelStyle(.titleAndIcon)
                .disabled(selected.map { !history.canReprint($0) } ?? true)
                .help("Put this print back in the Print Queue")
                Button { if let r = selected { reveal(r) } } label: {
                    Label("Show in Finder", systemImage: "folder")
                }
                .labelStyle(.titleAndIcon)
                .disabled(selected.map { !history.canReprint($0) } ?? true)
            }
        }
        .frame(minWidth: 820, minHeight: 440)
    }

    private var summary: some View {
        HStack(spacing: 28) {
            SummaryFigure(title: "Prints", value: "\(history.records.count)")
            SummaryFigure(title: "Finished", value: history.records.isEmpty ? "—"
                          : "\(history.finishedCount) (\(Int((Double(history.finishedCount) / Double(history.records.count) * 100).rounded()))%)")
            SummaryFigure(title: "Printing time", value: String(format: "%.1f h", history.totalHours))
            SummaryFigure(title: "Filament", value: history.totalGrams > 0 ? String(format: "%.0f g", history.totalGrams) : "—")
            Spacer()
        }
    }

    private var table: some View {
        Table(rows, selection: $selection) {
            TableColumn("Print") { r in
                HStack(spacing: 6) {
                    Image(systemName: r.outcome.systemImage).foregroundStyle(color(r.outcome))
                    Text(r.name).lineLimit(1).truncationMode(.middle)
                }
                .help(r.note ?? r.outcome.title)
            }
            .width(min: 180, ideal: 260)
            TableColumn("Started") { r in
                Text((r.startMeasured ? "" : "≈ ") + r.startedAt.formatted(date: .abbreviated, time: .shortened))
                    .monospacedDigit()
            }
            .width(min: 130, ideal: 150)
            TableColumn("Took") { r in
                Text(duration(r.seconds)).monospacedDigit()
            }
            .width(min: 60, ideal: 70)
            TableColumn("vs. slicer") { r in
                Text(versusEstimate(r)).monospacedDigit().foregroundStyle(.secondary)
            }
            .width(min: 70, ideal: 90)
            TableColumn("Filament") { r in
                Text(r.filamentG.map { String(format: "%.1f g", $0) }
                     ?? r.filamentMM.map { String(format: "%.2f m", $0 / 1000) } ?? "—")
                    .monospacedDigit()
            }
            .width(min: 60, ideal: 70)
            TableColumn("Result") { r in
                Text(r.outcome == .finished ? "Finished" : "\(r.outcome.title) at \(Int(r.progress * 100))%")
                    .foregroundStyle(color(r.outcome))
            }
            .width(min: 90, ideal: 110)
            TableColumn("Via") { r in
                Text(r.method).foregroundStyle(.secondary)
            }
            .width(min: 50, ideal: 60)
        }
        .contextMenu(forSelectionType: PrintRecord.ID.self) { ids in
            if ids.count == 1, let id = ids.first, let r = history.records.first(where: { $0.id == id }) {
                Button("Print Again") { reprint(r) }.disabled(!history.canReprint(r))
                Button("Show in Finder") { reveal(r) }.disabled(!history.canReprint(r))
                Divider()
            }
            Button("Remove from History", role: .destructive) {
                for id in ids { history.remove(id) }
            }
        } primaryAction: { ids in
            if ids.count == 1, let id = ids.first, let r = history.records.first(where: { $0.id == id }) {
                reprint(r)
            }
        }
    }

    private func reprint(_ r: PrintRecord) {
        notice = history.reprint(r)
            ? "“\(r.name)” is back in the Print Queue. Start it from the sidebar or the queue."
            : "Couldn't find the G-code for “\(r.name)” any more."
    }

    private func reveal(_ r: PrintRecord) {
        guard let path = r.gcodePath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private func versusEstimate(_ r: PrintRecord) -> String {
        guard r.outcome == .finished, let est = r.estimatedSeconds, est > 0 else { return "—" }
        let f = r.seconds / est
        if abs(f - 1) < 0.03 { return "on time" }
        return String(format: "%+.0f%%", (f - 1) * 100)
    }

    private func color(_ o: PrintRecord.Outcome) -> Color {
        switch o {
        case .finished: return .green
        case .stopped: return .secondary
        case .failed: return .red
        }
    }
}

private struct SummaryFigure: View {
    let title: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
        }
    }
}

struct HistoryMenuButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Print History…") {
            openWindow(id: "history")
            NSApp.activate(ignoringOtherApps: true)
        }
        .keyboardShortcut("y", modifiers: [.command])
    }
}
