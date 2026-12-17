import SwiftUI
import AppKit

/// The Printer Control window. Every button sends commands only when pressed. Motion,
/// homing, extrusion, leveling and starting a print are locked while a job is on the
/// SD card; risky actions ask for confirmation first. The look (cards, buttons, chips,
/// pills, jog pad) lives in ControlStyles.swift.
struct ControlPanelView: View {
    @Environment(PrinterModel.self) private var printer
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var scheme

    @State private var step: Double = 10
    @State private var extrudeAmount: Double = 10
    @State private var nozzleTarget = 210
    @State private var bedTarget = 60
    @State private var fanPercent: Double = 0
    @State private var speedPercent = 100
    @State private var flowPercent = 100
    @State private var pending: PendingAction?
    @State private var showReport = false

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
                PowerWarningBanner()
                statusBanner
                Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 16) {
                    GridRow {
                        motionCard
                        temperatureCard
                    }
                    GridRow {
                        tuningCard
                        extruderCard
                    }
                    GridRow {
                        bltouchCard
                        levelingCard
                    }
                }
            }
            .padding(20)
        }
        .background(ControlTheme.windowBackground(scheme))
        .buttonStyle(ControlButtonStyle())
        .fontDesign(.rounded)
        .tint(ControlTheme.green)
        .frame(minWidth: 1260, minHeight: 680)
        .disabled(!printer.canControl)
        .sheet(isPresented: $showReport) { ReportSheet() }
        .task(id: printer.canControl) {
            if printer.canControl && printer.probeOffsetZ == nil { printer.refreshProbeSettings() }
        }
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
                   systemImage: "lock.fill", color: ControlTheme.orange)
        } else if printer.isPaused {
            banner("Print paused. Motion is locked until you resume or stop the print.",
                   systemImage: "pause.circle.fill", color: ControlTheme.orange)
        } else {
            banner("Connected and idle. Commands are sent as soon as you press a button.",
                   systemImage: "checkmark.circle.fill", color: ControlTheme.green)
        }
    }

    private func banner(_ text: String, systemImage: String, color: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Label {
            Text(text).foregroundStyle(.primary)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(color)
        }
        .font(.system(size: 13, design: .rounded))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(shape.fill(color.opacity(0.08)))
        .overlay(shape.strokeBorder(color.opacity(0.35)))
    }

    // MARK: - Motion

    private var motionCard: some View {
        ControlCard(title: "Motion", systemImage: "move.3d", art: .controlMotion) {
            HStack {
                Text(positionText)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Spacer()
                Button { printer.refreshPosition() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(ControlIconButtonStyle())
                    .help("Ask the printer for its position (M114)")
            }
            HStack(spacing: 6) {
                RowLabel("Home")
                Button { printer.home() } label: { Label("All", systemImage: "house") }
                Button("X") { printer.home(["X"]) }
                Button("Y") { printer.home(["Y"]) }
                Button("Z") { printer.home(["Z"]) }
            }
            .disabled(!printer.canMove)

            HStack(spacing: 6) {
                RowLabel("Step")
                ChipPicker(options: [("0.1 mm", 0.1), ("1 mm", 1.0), ("10 mm", 10.0), ("50 mm", 50.0)],
                           selection: $step)
            }

            jogPad

            if printer.canMove && printer.homedAxes.isEmpty {
                Text("Home first: jogging unlocks for each axis once it's homed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Button { printer.moveToCenter() } label: { Label("Move to center", systemImage: "scope") }
                    .disabled(!printer.canMove || !printer.homedAxes.isSuperset(of: ["X", "Y", "Z"]))
                Button { printer.motorsOff() } label: { Label("Motors off", systemImage: "power") }
                    .disabled(!printer.canMove)
                    .help("Disable steppers (M84). Axes must be homed again.")
            }
        }
    }

    /// A round XY pad with a separate Z column.
    private var jogPad: some View {
        HStack(alignment: .center, spacing: 26) {
            ZStack {
                Circle()
                    .fill(Color.primary.opacity(0.04))
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.08)))
                    .frame(width: 136, height: 136)
                Circle()
                    .strokeBorder(ControlTheme.green, lineWidth: 1.5)
                    .frame(width: 16, height: 16)
                jogButton("Y+", "Y", +1, "arrow.up").offset(y: -45)
                jogButton("Y−", "Y", -1, "arrow.down").offset(y: 45)
                jogButton("X−", "X", -1, "arrow.left").offset(x: -45)
                jogButton("X+", "X", +1, "arrow.right").offset(x: 45)
            }
            .frame(width: 136, height: 136)
            VStack(spacing: 10) {
                jogButton("Z+", "Z", +1, "arrow.up.to.line")
                jogButton("Z−", "Z", -1, "arrow.down.to.line")
            }
            .padding(6)
            .background(Capsule().fill(Color.primary.opacity(0.04)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
        }
        .padding(.leading, 8)
    }

    private func jogButton(_ label: String, _ axis: String, _ sign: Double, _ symbol: String) -> some View {
        Button { printer.jog(axis, by: sign * step) } label: {
            VStack(spacing: 1) {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                Text(label).font(.system(size: 9.5, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(JogButtonStyle())
        .disabled(!printer.canMove || !printer.homedAxes.contains(axis))
        .accessibilityLabel("Jog \(label)")
    }

    private var positionText: String {
        guard let p = printer.position else { return "Position unknown" }
        return String(format: "X %.1f  ·  Y %.1f  ·  Z %.2f", p.x, p.y, p.z)
    }

    // MARK: - Temperature

    private var temperatureCard: some View {
        ControlCard(title: "Temperature and fan", systemImage: "thermometer.medium", art: .controlTemperature) {
            heaterRow("Nozzle", current: printer.nozzleTemp, target: printer.nozzleTarget,
                      value: $nozzleTarget, range: 0...260) { printer.setNozzle($0) }
            heaterRow("Bed", current: printer.bedTemp, target: printer.bedTarget,
                      value: $bedTarget, range: 0...100) { printer.setBed($0) }
            HStack(spacing: 6) {
                RowLabel("Preheat")
                Button { printer.preheat(nozzle: 210, bed: 60) } label: { Label("PLA 210° / 60°", systemImage: "flame") }
                Button { printer.preheat(nozzle: 235, bed: 80) } label: { Label("PETG 235° / 80°", systemImage: "flame") }
                Button { printer.coolDown() } label: { Label("Cool down", systemImage: "snowflake") }
            }
            if printer.isPrinting {
                Text("Changing temperatures mid-print affects the print. Use small steps.")
                    .font(.caption).foregroundStyle(ControlTheme.orange)
            }
            Divider().opacity(0.6)
            HStack(spacing: 6) {
                RowLabel("Fan")
                Slider(value: $fanPercent, in: 0...100, step: 5) { editing in
                    if !editing { printer.setFan(percent: fanPercent) }
                }
                .controlSize(.small)
                Text("\(Int(fanPercent))%")
                    .font(.system(size: 12, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .trailing)
                Button("Off") { fanPercent = 0; printer.setFan(percent: 0) }
            }
        }
    }

    private func heaterRow(_ name: String, current: Double?, target: Double?,
                           value: Binding<Int>, range: ClosedRange<Int>, set: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 6) {
            RowLabel(name)
            Text(current.map { String(format: "%.1f°", $0) } ?? "—")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(heatColor(current))
                .frame(width: 56, alignment: .trailing)
            Text(target.map { String(format: "→ %.0f°", $0) } ?? "")
                .font(.system(size: 12, design: .rounded))
                .monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 46, alignment: .leading)
            Spacer(minLength: 4)
            ValuePill(value: value, range: range, step: 5, unit: "°")
            Button("Set") { set(value.wrappedValue) }
                .buttonStyle(ControlButtonStyle(kind: .primary))
            Button("Off") { set(0) }
        }
    }

    /// Warm colour once a heater is well above room temperature.
    private func heatColor(_ temp: Double?) -> Color {
        guard let temp else { return .secondary }
        return temp >= 50 ? ControlTheme.orange : .primary
    }

    // MARK: - Extruder

    private var extruderCard: some View {
        ControlCard(title: "Extruder", systemImage: "arrow.down.to.line.compact", art: .controlExtruder) {
            HStack(spacing: 6) {
                RowLabel("Amount")
                ChipPicker(options: [("5 mm", 5.0), ("10 mm", 10.0), ("25 mm", 25.0), ("50 mm", 50.0)],
                           selection: $extrudeAmount)
            }
            HStack(spacing: 6) {
                Button { printer.extrude(extrudeAmount) } label: { Label("Extrude", systemImage: "drop") }
                    .buttonStyle(ControlButtonStyle(kind: .primary))
                    .disabled(!printer.canMove || !printer.nozzleHotEnough)
                Button { printer.extrude(-extrudeAmount) } label: { Label("Retract", systemImage: "arrow.up") }
                    .disabled(!printer.canMove || !printer.nozzleHotEnough)
                Spacer()
                Button {
                    pending = PendingAction(
                        title: "Start a filament change?",
                        message: "Sends M600. The printer parks the nozzle, unloads the filament and waits for you to load the new one and confirm on its screen. Works mid-print if the firmware supports it.",
                        button: "Change filament") { printer.filamentChange() }
                } label: {
                    Label("Filament change…", systemImage: "arrow.triangle.2.circlepath")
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
        ControlCard(title: "Live tuning", systemImage: "slider.horizontal.3", art: .controlTuning) {
            HStack(spacing: 6) {
                RowLabel("Speed")
                ValuePill(value: $speedPercent, range: 10...300, step: 5, unit: "%")
                Spacer()
                Button("Set") { printer.setSpeed(percent: speedPercent) }
                    .buttonStyle(ControlButtonStyle(kind: .primary))
                Button("100%") { speedPercent = 100; printer.setSpeed(percent: 100) }
            }
            HStack(spacing: 6) {
                RowLabel("Flow")
                ValuePill(value: $flowPercent, range: 50...150, step: 1, unit: "%")
                Spacer()
                Button("Set") { printer.setFlow(percent: flowPercent) }
                    .buttonStyle(ControlButtonStyle(kind: .primary))
                Button("100%") { flowPercent = 100; printer.setFlow(percent: 100) }
            }
            HStack(spacing: 6) {
                RowLabel("Z offset")
                ForEach([-0.05, -0.01, 0.01, 0.05], id: \.self) { dz in
                    Button(String(format: "%+.2f", dz)) { printer.babystep(dz) }
                        .buttonStyle(ChipButtonStyle())
                }
                .chipGroup()
                Spacer()
                Text(String(format: "%+.2f mm", printer.babystepTotal))
                    .font(.system(size: 12, design: .rounded))
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            .help("Babystep Z (M290) nudges the nozzle live during a print: − moves it closer to the bed. To keep a change for later prints, set the probe Z offset in the BLTouch card and save it.")
        }
    }

    // MARK: - BLTouch

    private var bltouchCard: some View {
        ControlCard(title: "BLTouch", systemImage: "arrow.down.to.line", art: .controlBltouch) {
            HStack(spacing: 6) {
                RowLabel("Z offset")
                Text(printer.probeOffsetZ.map { String(format: "%+.2f mm", $0) } ?? "—")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .monospacedDigit()
                if printer.probeOffsetUnsaved {
                    Text("Not saved").font(.caption).foregroundStyle(ControlTheme.orange)
                }
                Spacer()
                Button {
                    printer.refreshProbeSettings()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Read the offset from the printer's settings (M503)")
            }
            HStack(spacing: 6) {
                ForEach([-0.1, -0.05, 0.05, 0.1], id: \.self) { dz in
                    Button(String(format: "%+.2f", dz)) { printer.adjustProbeOffset(by: dz) }
                        .buttonStyle(ChipButtonStyle())
                }
                .chipGroup()
                Spacer()
                Button {
                    pending = PendingAction(
                        title: "Save the Z offset to the printer's memory?",
                        message: String(format: "Writes the Z offset (%+.2f mm) and the other current settings, including the bed mesh, to EEPROM (M500). They replace what the printer loads at startup.", printer.probeOffsetZ ?? 0),
                        button: "Save settings", destructive: true) { printer.saveSettings() }
                } label: {
                    Label("Save…", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(ControlButtonStyle(kind: .warning))
                .disabled(!printer.probeOffsetUnsaved)
            }
            .disabled(!printer.canMove || printer.probeOffsetZ == nil)
            .help("Probe Z offset (M851). More negative brings the nozzle closer to the bed. It's used from the next homing, which every print does.")
            Divider().opacity(0.6)
            HStack(spacing: 6) {
                RowLabel("Probe")
                ForEach(PrinterModel.ProbePin.allCases, id: \.self) { action in
                    Button {
                        if action == .selfTest {
                            pending = PendingAction(
                                title: "Run the BLTouch self-test?",
                                message: "The probe pin drops and lifts 10 times. Make sure the nozzle is at least 10 mm above the bed so the pin can't touch it. Nothing else moves.",
                                button: "Run self-test") { printer.probePin(.selfTest) }
                        } else {
                            printer.probePin(action)
                        }
                    } label: {
                        Label(action.rawValue, systemImage: probeSymbol(action))
                    }
                    .help(action.help)
                }
            }
            .disabled(!printer.canMove)
            Text("Keep the nozzle 10 mm or more above the bed when you deploy or test the pin.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func probeSymbol(_ action: PrinterModel.ProbePin) -> String {
        switch action {
        case .selfTest: return "checkmark.circle"
        case .deploy: return "arrow.down"
        case .stow: return "arrow.up"
        case .resetAlarm: return "arrow.counterclockwise"
        }
    }

    // MARK: - Leveling and settings

    private var levelingCard: some View {
        ControlCard(title: "Bed mesh and settings", systemImage: "square.grid.3x3", art: .controlMesh) {
            Text(printer.levelingActive == false
                 ? "Leveling is off right now. Every print's start G-code probes a fresh mesh and turns it on."
                 : "Every print's start G-code probes a fresh mesh with the BLTouch before printing.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button {
                    pending = PendingAction(
                        title: "Run auto bed leveling?",
                        message: "Homes all axes, then probes the bed with the BLTouch (G28, G29). It takes a few minutes. For best results preheat the bed first. The new mesh is used until the printer restarts unless you save it.",
                        button: "Level bed") { printer.autoLevel() }
                } label: {
                    Label("Auto-level…", systemImage: "square.grid.3x3")
                }
                .buttonStyle(ControlButtonStyle(kind: .primary))
                .disabled(!printer.canMove)
                Button {
                    printer.showMesh()
                    showReport = true
                } label: {
                    Label("Show mesh", systemImage: "square.grid.3x3.topleft.filled")
                }
                .help("Show the current bed mesh as a colour map (M420 V)")
            }
            HStack(spacing: 6) {
                Button {
                    pending = PendingAction(
                        title: "Save settings to the printer's memory?",
                        message: "Writes the current settings, including the bed mesh and the BLTouch Z offset, to EEPROM (M500). They replace what the printer loads at startup.",
                        button: "Save settings", destructive: true) { printer.saveSettings() }
                } label: {
                    Label("Save to printer…", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(ControlButtonStyle(kind: .warning))
                .disabled(!printer.canMove)
                Button {
                    printer.firmwareInfo()
                    showReport = true
                } label: {
                    Label("Firmware info", systemImage: "info.circle")
                }
                Button {
                    printer.reportSettings()
                    showReport = true
                } label: {
                    Label("Show settings", systemImage: "list.bullet.rectangle")
                }
            }
            HStack(spacing: 6) {
                Button {
                    openWindow(id: "firmware")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Label("Update firmware…", systemImage: "arrow.down.circle")
                }
                .help("Download new firmware and put it on an SD card, with step-by-step help")
                if FirmwareUpdater.shared.updateAvailable {
                    Text("New version available").font(.caption.weight(.medium)).foregroundStyle(.green)
                } else if let fw = FirmwareUpdater.shared.installed {
                    Text(fw.shortName).font(.caption).foregroundStyle(.secondary)
                }
            }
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

/// A report from the printer (firmware info, settings or bed mesh), ready to copy.
struct ReportSheet: View {
    @Environment(PrinterModel.self) private var printer
    @Environment(\.dismiss) private var dismiss

    private var text: String { printer.reportLines.joined(separator: "\n") }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(printer.reportKind?.rawValue ?? "Report").font(.title3.weight(.semibold))
                if let kind = printer.reportKind {
                    Text(kind.command).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
                }
                Spacer()
                if !printer.reportComplete { ProgressView().controlSize(.small) }
            }
            if printer.reportKind == .mesh, let mesh = BedMesh(lines: printer.reportLines) {
                BedMeshMap(mesh: mesh)
            }
            ScrollView {
                Text(printer.reportLines.isEmpty
                     ? (printer.reportComplete ? "The printer didn't send anything back." : "Waiting for the printer…")
                     : text)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .padding(8)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
            HStack {
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                .disabled(printer.reportLines.isEmpty)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 640, height: printer.reportKind == .mesh ? 620 : 460)
    }
}
