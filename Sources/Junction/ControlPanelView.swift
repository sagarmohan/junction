import SwiftUI
import AppKit

/// The Printer Control window. Every button sends commands only when pressed. Motion,
/// homing, extrusion, leveling and starting a print are locked while a job is on the
/// SD card; risky actions ask for confirmation first.
struct ControlPanelView: View {
    @Environment(PrinterModel.self) private var printer

    @State private var step: Double = 10
    @State private var extrudeAmount: Double = 10
    @State private var nozzleTarget = 210
    @State private var bedTarget = 60
    @State private var fanPercent: Double = 0
    @State private var speedPercent = 100
    @State private var flowPercent = 100
    @State private var selectedFile: SDFile.ID?
    @State private var customCommand = ""
    @State private var pending: PendingAction?

    struct PendingAction: Identifiable {
        let id = UUID()
        let title: String
        let message: String
        let button: String
        var destructive = false
        let action: () -> Void
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                statusBanner
                Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 16) {
                    GridRow {
                        motionCard
                        temperatureCard
                    }
                    GridRow {
                        printJobCard
                        VStack(spacing: 16) {
                            tuningCard
                            extruderCard
                        }
                    }
                    GridRow {
                        levelingCard
                        consoleCard
                    }
                }
            }
            .padding(20)
        }
        .frame(minWidth: 860, minHeight: 640)
        .disabled(!printer.canControl)
        .confirmationDialog(pending?.title ?? "",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            presenting: pending) { p in
            Button(p.button, role: p.destructive ? .destructive : nil) { p.action() }
            Button("Cancel", role: .cancel) {}
        } message: { p in
            Text(p.message)
        }
    }

    // MARK: - Status

    @ViewBuilder
    private var statusBanner: some View {
        if !printer.canControl {
            banner("Not connected. Connect to the printer in the main window to use these controls.",
                   systemImage: "cable.connector.slash", color: .secondary)
        } else if printer.isPrinting {
            banner("Printing. Motion, homing, extrusion and leveling are locked. Live tuning, temperatures, fan, pause and stop still work.",
                   systemImage: "lock.fill", color: .orange)
        } else if printer.isPaused {
            banner("Print paused. Motion is locked until you resume or stop the print.",
                   systemImage: "pause.circle.fill", color: .orange)
        } else {
            banner("Connected and idle. Commands are sent as soon as you press a button.",
                   systemImage: "checkmark.circle.fill", color: .green)
        }
    }

    private func banner(_ text: String, systemImage: String, color: Color) -> some View {
        Label(text, systemImage: systemImage)
            .font(.callout)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Motion

    private var motionCard: some View {
        card("Motion", systemImage: "move.3d") {
            HStack {
                Text(positionText).monospacedDigit().font(.callout)
                Spacer()
                Button { printer.refreshPosition() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Ask the printer for its position (M114)")
            }
            HStack {
                Text("Home").foregroundStyle(.secondary)
                Button("All") { printer.home() }
                Button("X") { printer.home(["X"]) }
                Button("Y") { printer.home(["Y"]) }
                Button("Z") { printer.home(["Z"]) }
            }
            .disabled(!printer.canMove)

            Picker("Step", selection: $step) {
                Text("0.1").tag(0.1)
                Text("1").tag(1.0)
                Text("10").tag(10.0)
                Text("50").tag(50.0)
            }
            .pickerStyle(.segmented)

            HStack(alignment: .center, spacing: 24) {
                Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                    GridRow {
                        Color.clear.frame(width: 1, height: 1)
                        jogButton("Y+", "Y", +1, "arrow.up")
                        Color.clear.frame(width: 1, height: 1)
                    }
                    GridRow {
                        jogButton("X−", "X", -1, "arrow.left")
                        Image(systemName: "scope").foregroundStyle(.secondary)
                        jogButton("X+", "X", +1, "arrow.right")
                    }
                    GridRow {
                        Color.clear.frame(width: 1, height: 1)
                        jogButton("Y−", "Y", -1, "arrow.down")
                        Color.clear.frame(width: 1, height: 1)
                    }
                }
                VStack(spacing: 6) {
                    jogButton("Z+", "Z", +1, "arrow.up.to.line")
                    jogButton("Z−", "Z", -1, "arrow.down.to.line")
                }
            }
            .frame(maxWidth: .infinity)

            if printer.canMove && printer.homedAxes.isEmpty {
                Text("Home first: jogging unlocks for each axis once it's homed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("Move to center") { printer.moveToCenter() }
                    .disabled(!printer.canMove || !printer.homedAxes.isSuperset(of: ["X", "Y", "Z"]))
                Button("Motors off") { printer.motorsOff() }
                    .disabled(!printer.canMove)
                    .help("Disable steppers (M84). Axes must be homed again.")
            }
        }
    }

    private func jogButton(_ label: String, _ axis: String, _ sign: Double, _ symbol: String) -> some View {
        Button { printer.jog(axis, by: sign * step) } label: {
            Label(label, systemImage: symbol).labelStyle(.titleAndIcon).frame(minWidth: 52)
        }
        .disabled(!printer.canMove || !printer.homedAxes.contains(axis))
    }

    private var positionText: String {
        guard let p = printer.position else { return "Position unknown" }
        return String(format: "X %.1f   Y %.1f   Z %.2f", p.x, p.y, p.z)
    }

    // MARK: - Temperature

    private var temperatureCard: some View {
        card("Temperature and fan", systemImage: "thermometer.medium") {
            heaterRow("Nozzle", current: printer.nozzleTemp, target: printer.nozzleTarget,
                      value: $nozzleTarget, range: 0...260) { printer.setNozzle($0) }
            heaterRow("Bed", current: printer.bedTemp, target: printer.bedTarget,
                      value: $bedTarget, range: 0...100) { printer.setBed($0) }
            HStack {
                Text("Preheat").foregroundStyle(.secondary)
                Button("PLA 210° / 60°") { printer.preheat(nozzle: 210, bed: 60) }
                Button("PETG 235° / 80°") { printer.preheat(nozzle: 235, bed: 80) }
                Button("Cool down") { printer.coolDown() }
            }
            if printer.isPrinting {
                Text("Changing temperatures mid-print affects the print. Use small steps.")
                    .font(.caption).foregroundStyle(.orange)
            }
            Divider()
            HStack {
                Text("Fan").foregroundStyle(.secondary)
                Slider(value: $fanPercent, in: 0...100, step: 5) { editing in
                    if !editing { printer.setFan(percent: fanPercent) }
                }
                Text("\(Int(fanPercent))%").monospacedDigit().frame(width: 44, alignment: .trailing)
                Button("Off") { fanPercent = 0; printer.setFan(percent: 0) }
            }
        }
    }

    private func heaterRow(_ name: String, current: Double?, target: Double?,
                           value: Binding<Int>, range: ClosedRange<Int>, set: @escaping (Int) -> Void) -> some View {
        HStack {
            Text(name).frame(width: 52, alignment: .leading)
            Text(current.map { String(format: "%.1f°", $0) } ?? "—")
                .monospacedDigit().frame(width: 60, alignment: .trailing)
            Text(target.map { String(format: "→ %.0f°", $0) } ?? "")
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
            Spacer()
            Stepper(value: value, in: range, step: 5) {
                TextField("", value: value, format: .number)
                    .frame(width: 52)
                    .multilineTextAlignment(.trailing)
            }
            Button("Set") { set(value.wrappedValue) }
            Button("Off") { set(0) }
        }
    }

    // MARK: - Extruder

    private var extruderCard: some View {
        card("Extruder", systemImage: "arrow.down.to.line.compact") {
            Picker("Amount", selection: $extrudeAmount) {
                Text("5 mm").tag(5.0)
                Text("10 mm").tag(10.0)
                Text("25 mm").tag(25.0)
                Text("50 mm").tag(50.0)
            }
            .pickerStyle(.segmented)
            HStack {
                Button("Extrude") { printer.extrude(extrudeAmount) }
                    .disabled(!printer.canMove || !printer.nozzleHotEnough)
                Button("Retract") { printer.extrude(-extrudeAmount) }
                    .disabled(!printer.canMove || !printer.nozzleHotEnough)
                Spacer()
                Button("Filament change…") {
                    pending = PendingAction(
                        title: "Start a filament change?",
                        message: "Sends M600. The printer parks the nozzle, unloads the filament and waits for you to load the new one and confirm on its screen. Works mid-print if the firmware supports it.",
                        button: "Change filament") { printer.filamentChange() }
                }
            }
            .disabled(!printer.canControl)
            if !printer.nozzleHotEnough {
                Text("Heat the nozzle to at least 180° to extrude or retract.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Live tuning

    private var tuningCard: some View {
        card("Live tuning", systemImage: "slider.horizontal.3") {
            HStack {
                Text("Speed").frame(width: 60, alignment: .leading)
                Stepper("\(speedPercent)%", value: $speedPercent, in: 10...300, step: 5).monospacedDigit()
                Spacer()
                Button("Set") { printer.setSpeed(percent: speedPercent) }
                Button("100%") { speedPercent = 100; printer.setSpeed(percent: 100) }
            }
            HStack {
                Text("Flow").frame(width: 60, alignment: .leading)
                Stepper("\(flowPercent)%", value: $flowPercent, in: 50...150, step: 1).monospacedDigit()
                Spacer()
                Button("Set") { printer.setFlow(percent: flowPercent) }
                Button("100%") { flowPercent = 100; printer.setFlow(percent: 100) }
            }
            HStack {
                Text("Z offset").frame(width: 60, alignment: .leading)
                ForEach([-0.05, -0.01, 0.01, 0.05], id: \.self) { dz in
                    Button(String(format: "%+.2f", dz)) { printer.babystep(dz) }
                }
                Spacer()
                Text(String(format: "%+.2f mm", printer.babystepTotal)).monospacedDigit().foregroundStyle(.secondary)
            }
            .help("Babystep Z (M290): − moves the nozzle closer to the bed")
        }
    }

    // MARK: - Print job

    private var printJobCard: some View {
        card("Print from SD card", systemImage: "sdcard") {
            HStack {
                Button("Refresh files") { printer.listSDFiles() }
                Button("Mount card") { printer.mountSDCard() }
                    .disabled(!printer.canMove)
                    .help("Re-initialise the SD card (M21)")
                Spacer()
            }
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
            .frame(minHeight: 140)
            .overlay {
                if printer.sdFiles.isEmpty {
                    Text("Press Refresh files to list the card.").font(.callout).foregroundStyle(.secondary)
                }
            }
            HStack {
                Button("Start print…") {
                    guard let file = printer.sdFiles.first(where: { $0.id == selectedFile }) else { return }
                    pending = PendingAction(
                        title: "Start printing \(file.displayName)?",
                        message: "The printer will heat up and run the file's start G-code, including homing and leveling. Make sure the bed is clear.",
                        button: "Start print") { printer.startPrint(file) }
                }
                .disabled(!printer.canMove || selectedFile == nil)
                Spacer()
                Button("Pause") { printer.pausePrint() }
                    .disabled(!printer.isPrinting)
                Button("Resume") { printer.resumePrint() }
                    .disabled(!printer.isPaused)
                Button("Stop…") {
                    pending = PendingAction(
                        title: "Stop this print?",
                        message: "Aborts the SD print (M524). It can't be resumed. Heaters stay on until you cool down.",
                        button: "Stop print", destructive: true) { printer.stopPrint() }
                }
                .disabled(!printer.jobActive)
            }
        }
    }

    // MARK: - Leveling and settings

    private var levelingCard: some View {
        card("Bed leveling and settings", systemImage: "square.grid.3x3") {
            HStack {
                Button("Auto-level…") {
                    pending = PendingAction(
                        title: "Run auto bed leveling?",
                        message: "Homes all axes, then probes the bed with the BLTouch (G28, G29). It takes a few minutes. For best results preheat the bed first. The new mesh is used until the printer restarts unless you save it.",
                        button: "Level bed") { printer.autoLevel() }
                }
                .disabled(!printer.canMove)
                Button("Show mesh") { printer.showMesh() }
                    .help("Print the stored bed mesh in the console (M420 V)")
            }
            HStack {
                Button("Save to printer…") {
                    pending = PendingAction(
                        title: "Save settings to the printer's memory?",
                        message: "Writes the current settings, including the bed mesh and Z offset, to EEPROM (M500). They replace what the printer loads at startup.",
                        button: "Save settings", destructive: true) { printer.saveSettings() }
                }
                .disabled(!printer.canMove)
                Button("Firmware info") { printer.firmwareInfo() }
                Button("Show settings") { printer.reportSettings() }
            }
        }
    }

    // MARK: - Console

    private var consoleCard: some View {
        card("Console", systemImage: "terminal") {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(printer.consoleLines.suffix(120).enumerated()), id: \.offset) { i, line in
                            Text(line).font(.system(size: 10, design: .monospaced)).id(i)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                }
                .frame(height: 150)
                .onChange(of: printer.consoleLines.count) {
                    proxy.scrollTo(min(printer.consoleLines.count, 120) - 1, anchor: .bottom)
                }
            }
            HStack {
                TextField("G-code, e.g. M114", text: $customCommand)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.callout, design: .monospaced))
                    .onSubmit(sendCustom)
                Button("Send", action: sendCustom)
                    .disabled(customCommand.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text("Read-only commands are sent straight away; anything else asks first.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func sendCustom() {
        let command = customCommand.trimmingCharacters(in: .whitespaces)
        guard !command.isEmpty else { return }
        if PrinterModel.isReadOnly(command) {
            printer.sendCustom(command)
            customCommand = ""
        } else {
            pending = PendingAction(
                title: "Send \(command)?",
                message: printer.isPrinting
                    ? "A print is running. This command may move, heat or change the printer while it prints."
                    : "This command may move, heat or change the printer.",
                button: "Send") {
                    printer.sendCustom(command)
                    customCommand = ""
                }
        }
    }

    // MARK: - Helpers

    private func card<Content: View>(_ title: String, systemImage: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) { content() }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label(title, systemImage: systemImage)
        }
    }
}

/// Opens the Control window.
struct ControlMenuButton: View {
    @Environment(\.openWindow) private var openWindow
    var withShortcut = true

    var body: some View {
        let button = Button("Control Panel…") {
            openWindow(id: "control")
            NSApp.activate(ignoringOtherApps: true)
        }
        if withShortcut {
            button.keyboardShortcut("k", modifiers: [.command])
        } else {
            button
        }
    }
}
