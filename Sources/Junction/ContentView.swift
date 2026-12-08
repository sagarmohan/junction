import SwiftUI
import AppKit
import Charts
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(PrinterModel.self) private var printer
    @State private var showImporter = false
    @State private var simSpeed: Double = 60
    @State private var showConsole = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 270)
                .background(.background.secondary)
            Divider()
            main
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [UTType(filenameExtension: "gcode") ?? .data, .data]) { result in
            if case .success(let url) = result { printer.loadFile(url) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: { $0.pathExtension.lowercased() == "gcode" }) ?? urls.first else { return false }
            printer.loadFile(url)
            return true
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        @Bindable var printer = printer
        return VStack(alignment: .leading, spacing: 18) {
            Text("Junction")
                .font(.title2.weight(.semibold))

            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Picker("Port", selection: $printer.selectedPort) {
                            if printer.ports.isEmpty { Text("No printer found").tag(String?.none) }
                            ForEach(printer.ports, id: \.self) { p in
                                Text(p.replacingOccurrences(of: "/dev/", with: "")).tag(String?.some(p))
                            }
                        }
                        .labelsHidden()
                        Button { printer.refreshPorts() } label: { Image(systemName: "arrow.clockwise") }
                            .help("Rescan USB ports")
                    }
                    HStack {
                        Circle().fill(statusColor).frame(width: 8, height: 8)
                        Text(printer.connection.label).font(.callout).lineLimit(2)
                        Spacer()
                        if printer.isConnectedOrTrying {
                            Button("Disconnect") { printer.disconnect() }
                        } else {
                            Button("Connect") { printer.connect() }
                                .disabled(printer.selectedPort == nil)
                                .keyboardShortcut(.defaultAction)
                        }
                    }
                    Toggle("Connect and reconnect automatically", isOn: $printer.autoConnect)
                        .font(.caption)
                        .toggleStyle(.checkbox)
                }
                .padding(4)
            } label: { Label("Printer", systemImage: "cable.connector") }

            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    if let file = printer.file {
                        Text(file.name).font(.callout.weight(.medium)).lineLimit(2)
                        if printer.fileWasAutoMatched {
                            Label("Matched automatically", systemImage: "checkmark.seal")
                                .font(.caption).foregroundStyle(.green)
                        }
                        infoRow("Layers", "\(file.layerCount)")
                        infoRow("Filament", filamentText(mm: file.totalFilamentMM, g: file.totalFilamentG))
                        infoRow("Slicer estimate", duration(file.estimatedTotalSeconds))
                    } else {
                        Text("Drop the .gcode file you're printing here, or open it.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    if let err = printer.fileError {
                        Text(err).font(.caption).foregroundStyle(.red)
                    }
                    Button("Open G-code…") { showImporter = true }
                    Divider()
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sliced files folder").font(.caption).foregroundStyle(.secondary)
                            Text(printer.watchFolder?.lastPathComponent ?? "None")
                                .font(.callout).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Button("Choose…") { chooseWatchFolder() }
                    }
                    .help("Junction loads the file here whose size matches the print on the SD card.")
                }
                .padding(4)
            } label: { Label("Job", systemImage: "doc.text") }

            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Speed", selection: $simSpeed) {
                        Text("60×").tag(60.0)
                        Text("300×").tag(300.0)
                        Text("1000×").tag(1000.0)
                    }
                    .pickerStyle(.segmented)
                    if printer.connection == .simulating {
                        Button("Stop simulation") { printer.stopSimulation() }
                    } else {
                        Button("Simulate print") { printer.startSimulation(speed: simSpeed) }
                            .disabled(printer.file?.estimatedTotalSeconds == nil || printer.isConnectedOrTrying)
                    }
                }
                .padding(4)
            } label: { Label("Simulate", systemImage: "play.circle") }

            Spacer()

            DisclosureGroup("Console", isExpanded: $showConsole) {
                ScrollView {
                    Text(printer.consoleLines.suffix(80).joined(separator: "\n"))
                        .font(.system(size: 10, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(height: 160)
            }
            .font(.callout)
        }
        .padding(16)
    }

    // MARK: - Main

    private var main: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if printer.finished {
                    Label(finishedBanner, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.title3.weight(.semibold))
                }
                if !printer.fileMatchesPrint, let f = printer.file, let total = printer.sdTotal {
                    Label("The loaded file (\(f.totalBytes.formatted()) bytes) doesn't match the print on the SD card (\(total.formatted()) bytes). Load the same .gcode you copied to the card.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout)
                }

                HStack(alignment: .center, spacing: 28) {
                    ProgressRing(progress: printer.progress ?? 0, label: statusText)
                        .frame(width: 210, height: 210)

                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 14) {
                        GridRow {
                            StatTile(title: "Layer", value: layerText, systemImage: "square.stack.3d.up")
                            StatTile(title: "Remaining", value: printer.finished ? "Done" : duration(printer.remainingSeconds), systemImage: "hourglass")
                        }
                        GridRow {
                            StatTile(title: printer.finished ? "Total time" : "Elapsed",
                                     value: duration(printer.finished ? printer.totalPrintSeconds : printer.elapsedSeconds),
                                     systemImage: "clock")
                            StatTile(title: printer.finished ? "Finished at" : "Finishes at",
                                     value: (printer.finished ? printer.finishedAt : printer.finishTime)
                                        .map { $0.formatted(date: .omitted, time: .shortened) } ?? "—",
                                     systemImage: "flag.checkered")
                        }
                        GridRow {
                            StatTile(title: "Filament used", value: filamentUsedText, systemImage: "scribble.variable")
                            StatTile(title: "Pace vs. slicer", value: paceText, systemImage: "speedometer")
                        }
                    }
                }

                temperatureCard

                RoundedRectangle(cornerRadius: 12)
                    .fill(.quaternary.opacity(0.5))
                    .frame(height: 180)
                    .overlay {
                        VStack(spacing: 6) {
                            Image(systemName: "cube.transparent").font(.largeTitle)
                            Text("3D print view arrives in v0.2").font(.callout)
                        }
                        .foregroundStyle(.secondary)
                    }
            }
            .padding(24)
        }
    }

    private var temperatureCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 32) {
                    tempReadout("Nozzle", printer.nozzleTemp, printer.nozzleTarget, .orange)
                    tempReadout("Bed", printer.bedTemp, printer.bedTarget, .blue)
                    Spacer()
                }
                Chart(printer.tempHistory) { s in
                    LineMark(x: .value("Time", s.time), y: .value("°C", s.nozzle), series: .value("Heater", "Nozzle"))
                        .foregroundStyle(.orange)
                    LineMark(x: .value("Time", s.time), y: .value("°C", s.bed), series: .value("Heater", "Bed"))
                        .foregroundStyle(.blue)
                }
                .chartYScale(domain: 0...260)
                .chartXAxis(.hidden)
                .frame(height: 110)
            }
            .padding(6)
        } label: { Label("Temperatures", systemImage: "thermometer.medium") }
    }

    // MARK: - Helpers

    private var statusColor: Color {
        switch printer.connection {
        case .connected: return .green
        case .connecting: return .yellow
        case .simulating: return .purple
        case .reconnecting: return .orange
        case .failed: return .red
        case .disconnected: return .gray
        }
    }

    private var statusText: String {
        if printer.finished { return "Done" }
        if printer.isPrinting { return printer.connection == .simulating ? "Simulating" : "Printing" }
        if printer.connection == .connected { return "Idle" }
        return "Not connected"
    }

    private var layerText: String {
        guard let file = printer.file, let snap = printer.snapshot else { return "—" }
        return "\(max(snap.layer, 0)) / \(file.layerCount)"
    }

    private var filamentUsedText: String {
        guard let mm = printer.filamentUsedMM, let file = printer.file else { return "—" }
        if let g = printer.filamentUsedG, let total = file.totalFilamentG {
            return String(format: "%.1f / %.1f g", g, total)
        }
        return String(format: "%.2f / %.2f m", mm / 1000, file.totalFilamentMM / 1000)
    }

    private var finishedBanner: String {
        var text = "Print finished"
        if let at = printer.finishedAt { text += " at \(at.formatted(date: .omitted, time: .shortened))" }
        if let total = printer.totalPrintSeconds { text += " · took \(duration(total))" }
        return text
    }

    private var paceText: String {
        // Pace needs a matching file and some real progress to compare against.
        guard printer.connection == .connected, printer.isPrinting, printer.snapshot != nil else { return "—" }
        let f = printer.speedFactor
        if abs(f - 1) < 0.02 { return "On estimate" }
        return String(format: "%.0f%% %@", abs(f - 1) * 100, f > 1 ? "slower" : "faster")
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.callout)
    }

    private func tempReadout(_ name: String, _ cur: Double?, _ target: Double?, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(cur.map { String(format: "%.1f°", $0) } ?? "—")
                    .font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(color)
                if let t = target {
                    Text(String(format: "/ %.0f°", t)).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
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

    private func filamentText(mm: Double, g: Double?) -> String {
        if let g { return String(format: "%.1f g · %.2f m", g, mm / 1000) }
        return String(format: "%.2f m", mm / 1000)
    }
}

func duration(_ seconds: Double?) -> String {
    guard let seconds, seconds.isFinite else { return "—" }
    let t = Int(seconds.rounded())
    let h = t / 3600, m = (t % 3600) / 60, s = t % 60
    if h > 0 { return "\(h)h \(m)m" }
    if m > 0 { return "\(m)m \(s)s" }
    return "\(s)s"
}

struct ProgressRing: View {
    let progress: Double
    let label: String

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 16)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.4), value: progress)
            VStack(spacing: 4) {
                Text("\(Int((progress * 100).rounded(.down)))%")
                    .font(.system(size: 46, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(label).font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(8)
    }
}

struct StatTile: View {
    let title: String
    let value: String
    let systemImage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: systemImage)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(minWidth: 150, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}
