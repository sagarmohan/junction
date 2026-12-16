import Foundation
import Observation

struct TempSample: Identifiable {
    let id = UUID()
    let time: Date
    let nozzle: Double
    let bed: Double
}

enum ConnectionState: Equatable {
    case disconnected
    case connecting
    case connected
    case simulating
    case reconnecting(String)
    case failed(String)

    var label: String {
        switch self {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .simulating: return "Simulating"
        case .reconnecting(let msg): return "\(msg). Reconnecting…"
        case .failed(let msg): return msg
        }
    }
}

private enum Keys {
    static let lastPort = "lastPort"
    static let lastFile = "lastFilePath"
    static let autoConnect = "autoConnect"
    static let watchFolder = "watchFolderPath"
}

@MainActor
@Observable
final class PrinterModel {
    static let shared = PrinterModel()

    // Connection
    var ports: [String] = []
    var selectedPort: String?
    var connection: ConnectionState = .disconnected
    /// Connect at launch to the last port, and reconnect after an unplug or power-cycle.
    var autoConnect: Bool = UserDefaults.standard.object(forKey: Keys.autoConnect) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(autoConnect, forKey: Keys.autoConnect)
            if !autoConnect { stopReconnecting() }
        }
    }

    // Live printer state
    var nozzleTemp: Double?
    var nozzleTarget: Double?
    var bedTemp: Double?
    var bedTarget: Double?
    var tempHistory: [TempSample] = []
    var sdByte: Int?
    var sdTotal: Int?
    var isPrinting = false
    var finished = false
    var finishedAt: Date?
    /// The SD card file Junction itself started (from the sidebar or an upload), so it can
    /// be deleted from the card once it finishes. `bytes` must match the printer's job size.
    var junctionSDJob: (name: String, bytes: Int)?
    /// When the current print started, if Junction saw it start (otherwise estimated).
    var measuredStart: Date?
    /// The queue item being printed, so it can move to the done folder when it finishes.
    var currentQueueItemID: UUID?
    @ObservationIgnored private var historyLogged = false
    @ObservationIgnored private var lastCheckpoint = Date.distantPast
    /// Set when a heater was asked to heat but didn't warm up: the printer's mains power is
    /// probably off and the board is running on USB power alone.
    var powerWarning: String?
    @ObservationIgnored private var heaterWatch: [String: (start: Date, startTemp: Double)] = [:]
    /// How long a heater gets to warm up by `heaterMinRise` before Junction says power looks off.
    static let heaterGrace: TimeInterval = 40
    static let heaterMinRise = 2.0
    /// When Junction last asked a heater to heat. With the power switch off, the board often
    /// browns out and reboots the moment a heater switches on, so a reboot soon after this
    /// also means the power looks off.
    @ObservationIgnored private var lastHeatCommandAt: Date?
    static let rebootAfterHeatWindow: TimeInterval = 10
    @ObservationIgnored private var lastBootSeenAt: Date?
    /// How long the finished print took (measured if we watched it from the start, else estimated).
    var totalPrintSeconds: Double?
    var lastPrinterLine = ""
    var consoleLines: [String] = []

    // Control panel state
    var sdFiles: [SDFile] = []
    /// Files the Mac or Windows left on the card (.Trashes, ._ files, Spotlight…), listed
    /// only when "Show hidden files" is on, but always deletable from Delete all.
    var sdHiddenFiles: [SDFile] = []
    var showHiddenSDFiles = UserDefaults.standard.bool(forKey: "showHiddenSDFiles") {
        didSet { UserDefaults.standard.set(showHiddenSDFiles, forKey: "showHiddenSDFiles") }
    }
    /// Deleting files from the card, with progress (see `deleteSDFiles`).
    var sdDeletion: SDDeletion?
    var position: (x: Double, y: Double, z: Double)?
    var homedAxes: Set<String> = []
    var babystepTotal: Double = 0
    /// BLTouch probe Z offset (M851 Z), read from M503; nil until the printer has said.
    var probeOffsetZ: Double?
    /// The probe offset was changed here and not yet saved with M500.
    var probeOffsetUnsaved = false
    /// Whether bed leveling is on (M420 S1), from M503 or M420 V.
    var levelingActive: Bool?
    /// The reply to a report command (M115, M503, M420 V), shown in a sheet.
    var reportKind: ReportKind?
    var reportLines: [String] = []
    var reportComplete = false
    @ObservationIgnored var collectingReport = false
    @ObservationIgnored private var collectingFiles: [SDFile]?

    // Printing from the queue (see PrinterQueue.swift)
    /// The current or last upload or USB print.
    var hostJob: HostJob?
    /// Maps the SD file Junction uploaded back to the original G-code.
    var sdMap: SDByteMap?
    /// The card size already noted in the console as "not exactly as expected".
    @ObservationIgnored private var approximateNoteTotal: Int?

    // Loaded G-code
    var file: GCodeFile?
    var fileError: String?
    /// The file being read in the background, for a "Loading…" note.
    var loadingFileName: String?
    @ObservationIgnored private var loadingURL: URL?
    /// A sliced files folder the user chose in Settings; nil means `defaultWatchFolder`.
    var watchFolder: URL? = UserDefaults.standard.string(forKey: Keys.watchFolder).map { URL(fileURLWithPath: $0, isDirectory: true) } {
        didSet {
            UserDefaults.standard.set(watchFolder?.path, forKey: Keys.watchFolder)
            lastAutoMatch = .distantPast
            autoMatchFile()
        }
    }
    /// Junction's own folder for sliced files, where its slicer saves G-code.
    static let defaultWatchFolder = SlicerPaths.output
    /// Folder of sliced files; the one whose size matches the SD job is loaded automatically.
    var matchFolder: URL { watchFolder ?? Self.defaultWatchFolder }
    /// Set when the loaded file was picked automatically from the watch folder.
    var fileWasAutoMatched = false
    @ObservationIgnored private var lastAutoMatch = Date.distantPast

    // Timing
    @ObservationIgnored private var firstObservation: (date: Date, slicerElapsed: Double)?
    private(set) var speedFactor: Double = 1.0

    @ObservationIgnored private var port: SerialPort?
    @ObservationIgnored private var pollTimer: Timer?
    @ObservationIgnored private var simTimer: Timer?
    @ObservationIgnored private var lastTempUpdate = Date.distantPast
    @ObservationIgnored private var lastSDUpdate = Date.distantPast
    @ObservationIgnored private var lastLineAt = Date.distantPast
    @ObservationIgnored private var reconnectTimer: Timer?
    @ObservationIgnored private var watchStart: (date: Date, byte: Int)?
    @ObservationIgnored private var didStartUp = false
    @ObservationIgnored private var resumeAfterSimulation = false

    private init() {
        refreshPorts()
    }

    /// Called once at launch: reloads the last G-code file and reconnects to the last port.
    func startUp() {
        guard !didStartUp else { return }
        didStartUp = true
        if let path = UserDefaults.standard.string(forKey: Keys.lastFile),
           FileManager.default.fileExists(atPath: path) {
            loadFile(URL(fileURLWithPath: path))
        }
        if autoConnect, let last = UserDefaults.standard.string(forKey: Keys.lastPort), ports.contains(last) {
            selectedPort = last
            connect()
        }
    }

    // MARK: - Derived values

    var progress: Double? {
        guard let byte = sdByte, let total = sdTotal, total > 0 else { return nil }
        return min(1, max(0, Double(byte) / Double(total)))
    }

    var fileMatchesPrint: Bool {
        guard let file, let total = sdTotal else { return true }
        return file.totalBytes == total || sdMap?.matches(file: file, sdTotal: total) == true
            || SDByteMap.isClose(file.totalBytes, total, tolerance: 0.005)
    }

    /// The printer's position in the loaded file. Same as `sdByte` unless the print is a
    /// file Junction uploaded (comments stripped), whose positions are mapped back.
    var fileByte: Int? {
        guard let file, let byte = sdByte, let total = sdTotal else { return nil }
        if file.totalBytes == total { return byte }
        if let map = sdMap, map.matches(file: file, sdTotal: total) { return map.sourceOffset(forSDByte: byte, sdTotal: total) }
        if SDByteMap.isClose(file.totalBytes, total, tolerance: 0.005), total > 0 {
            // Nearly the same size (a copy saved with different line endings, say): follow by progress.
            return min(file.totalBytes, Int((Double(byte) / Double(total) * Double(file.totalBytes)).rounded()))
        }
        return nil
    }

    /// The loaded file is following the print, but the card's copy isn't exactly the size
    /// expected, so positions are scaled (layer and time can be a little off).
    var fileFollowsApproximately: Bool {
        guard let file, let total = sdTotal, file.totalBytes != total else { return false }
        if let map = sdMap, map.matches(file: file, sdTotal: total) { return !map.isExact(sdTotal: total) }
        return SDByteMap.isClose(file.totalBytes, total, tolerance: 0.005)
    }

    var snapshot: GCodeFile.Snapshot? {
        guard let file, let byte = fileByte else { return nil }
        return file.snapshot(atByte: byte)
    }

    var remainingSeconds: Double? {
        guard let rem = snapshot?.slicerRemainingSeconds else { return nil }
        return rem * speedFactor
    }

    var elapsedSeconds: Double? {
        guard let file, let total = file.estimatedTotalSeconds, let rem = snapshot?.slicerRemainingSeconds else { return nil }
        return max(0, total - rem) * speedFactor
    }

    /// When the print started: seen by Junction, or worked back from the elapsed time.
    var startedAt: Date? {
        if let measuredStart { return measuredStart }
        if finished, let end = finishedAt, let total = totalPrintSeconds { return end.addingTimeInterval(-total) }
        return elapsedSeconds.map { Date().addingTimeInterval(-$0) }
    }

    var finishTime: Date? {
        remainingSeconds.map { Date().addingTimeInterval($0) }
    }

    var filamentUsedMM: Double? { snapshot?.filamentMM }

    var filamentUsedG: Double? {
        guard let mm = filamentUsedMM, let perMM = file?.filamentGramsPerMM else { return nil }
        return mm * perMM
    }

    var isPrintingOnPrinter: Bool { connection == .connected && isPrinting }

    var isConnectedOrTrying: Bool {
        switch connection {
        case .connected, .connecting, .reconnecting: return true
        default: return false
        }
    }

    // MARK: - Connection

    func refreshPorts() {
        ports = SerialPort.availablePorts()
        if selectedPort == nil || !(ports.contains(selectedPort ?? "")) {
            let last = UserDefaults.standard.string(forKey: Keys.lastPort)
            selectedPort = ports.first { $0 == last } ?? ports.first
        }
    }

    func connect() {
        guard let path = selectedPort else { return }
        stopReconnecting()
        closePort()
        connection = .connecting
        let p = SerialPort(path: path)
        p.onLine = { [weak self] line in
            Task { @MainActor in self?.handle(line: line) }
        }
        p.onClose = { [weak self] reason in
            Task { @MainActor in self?.portClosed(reason: reason) }
        }
        do {
            try p.open()
        } catch {
            connection = .failed(error.localizedDescription)
            return
        }
        port = p
        connection = .connected
        lastLineAt = Date()
        UserDefaults.standard.set(path, forKey: Keys.lastPort)
        // Give the board a moment in case opening the port reset it, then ask
        // Marlin to report temperatures every 2 s and SD progress every 3 s.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.connection == .connected else { return }
            self.requestAutoReports()
            // Which firmware is this? Read-only; also lets Junction spot a firmware update.
            self.readFirmwareVersion()
        }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollIfQuiet() }
        }
    }

    /// Asks Marlin to report temperatures every 2 s and SD progress every 3 s (read-only, safe mid-print).
    func requestAutoReports() {
        send("M155 S2")
        send("M27 S3")
        send("M105")
        send("M27")
    }

    /// User-initiated disconnect: also stops any automatic reconnect.
    func disconnect() {
        resumeAfterSimulation = false
        stopReconnecting()
        stopSimulation()
        closePort()
        if connection != .disconnected { connection = .disconnected }
    }

    private func closePort() {
        heaterWatch = [:]
        powerWarning = nil
        pollTimer?.invalidate()
        pollTimer = nil
        port?.close()
        port = nil
    }

    func send(_ command: String) {
        if Self.isHeatCommand(command) { lastHeatCommandAt = Date() }
        if let job = hostJob, job.isActive {
            // Mid-job, everything goes through the job's numbered stream.
            if job.sendPriority(command) {
                appendConsole("→ \(command)")
            } else {
                appendConsole("✕ \(command) (not sent: uploading to the SD card)")
            }
            return
        }
        port?.send(command)
        appendConsole("→ \(command)")
    }

    /// Writes a line straight to the port. Only HostJob uses this.
    func writeRaw(_ line: String) {
        port?.send(line)
    }

    private func portClosed(reason: String) {
        pollTimer?.invalidate()
        pollTimer = nil
        port = nil
        hostJob?.fail("The USB connection was lost (\(reason)).")
        if isPrinting && !finished {
            printerEvent(.connectionLost(reason))
        }
        if autoConnect {
            connection = .reconnecting(reason)
            startReconnecting()
        } else {
            connection = .failed(reason)
        }
    }

    // MARK: - Automatic reconnect

    private func startReconnecting() {
        reconnectTimer?.invalidate()
        reconnectTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tryReconnect() }
        }
    }

    private func stopReconnecting() {
        reconnectTimer?.invalidate()
        reconnectTimer = nil
    }

    private func tryReconnect() {
        guard case .reconnecting = connection else { stopReconnecting(); return }
        ports = SerialPort.availablePorts()
        let last = UserDefaults.standard.string(forKey: Keys.lastPort)
        // Same port as before, or the only printer-like port if the name changed.
        guard let path = ports.first(where: { $0 == last }) ?? (ports.count == 1 ? ports[0] : nil) else { return }
        selectedPort = path
        connect()
        if connection != .connected {
            // Port is there but not ready yet; keep trying.
            if case .failed(let msg) = connection { connection = .reconnecting(msg) }
            startReconnecting()
        }
    }

    /// Fallback for firmware without auto-reporting.
    private func pollIfQuiet() {
        // During a job the printer is busy answering the job; temperatures still auto-report.
        guard connection == .connected, hostJob?.isActive != true else { return }
        // While deleting from the card, an extra "ok" could be taken for the delete's.
        guard sdDeletion?.isRunning != true else { return }
        let now = Date()
        if now.timeIntervalSince(lastLineAt) > 20 {
            // Board may have rebooted (power-cycle with USB still powered): re-arm auto-reports.
            lastLineAt = now
            requestAutoReports()
            return
        }
        if now.timeIntervalSince(lastTempUpdate) > 6 { port?.send("M105") }
        if now.timeIntervalSince(lastSDUpdate) > 8 { port?.send("M27") }
    }

    // MARK: - Marlin output parsing

    private func handle(line: String) {
        lastPrinterLine = line
        lastLineAt = Date()
        if let job = hostJob, job.isActive {
            job.received(line)
            // Thousands of "ok"s would bury everything else in the console.
            if !line.hasPrefix("ok") { appendConsole(line) }
        } else {
            appendConsole(line)
        }

        // Report replies (M115, M503, M420 V) end with "ok"; polling traffic is skipped.
        if collectingReport {
            if (line == "ok" || line.hasPrefix("ok ")) && !line.hasPrefix("ok T:") {
                // A poll's "ok" can arrive first; only finish once something was collected.
                if !reportLines.isEmpty {
                    collectingReport = false
                    reportComplete = true
                }
            } else if !PrinterModel.isStatusLine(line) {
                var text = line
                if text.hasPrefix("echo:") { text.removeFirst(5) }
                reportLines.append(text)
            }
        }

        parseBLTouchLine(line)
        parseFirmwareLine(line)

        // SD card file list (M20)
        if line.hasPrefix("Begin file list") { collectingFiles = []; return }
        if line.hasPrefix("End file list") {
            let all = collectingFiles ?? []
            sdFiles = all.filter { !$0.isSystemFile }
            sdHiddenFiles = all.filter(\.isSystemFile)
            collectingFiles = nil
            sdDeletionListed()
            return
        }
        // M30 replies and their "ok", while deleting files from the card one by one.
        if sdDeletionReceived(line), !line.hasPrefix("ok") { return }
        if collectingFiles != nil {
            if var f = SDFile(listLine: line) {
                if f.date == nil { f.date = SDFile.rememberedUploadDate(f.name) }
                collectingFiles?.append(f)
            }
            return
        }
        // Position (M114): "X:10.00 Y:20.00 Z:5.00 E:0.00 Count X:…"
        if line.hasPrefix("X:"), line.contains(" Y:"), line.contains(" Z:") {
            let head = line.components(separatedBy: " Count").first ?? line
            var v: [String: Double] = [:]
            for part in head.split(separator: " ") {
                let kv = part.split(separator: ":", maxSplits: 1)
                if kv.count == 2, let d = Double(kv[1]) { v[String(kv[0])] = d }
            }
            if let x = v["X"], let y = v["Y"], let z = v["Z"] { position = (x, y, z) }
        }

        if Self.isBootLine(line) {
            boardRebooted()
        }
        if line.hasPrefix("Error:") || line.hasPrefix("!!") {
            printerEvent(.error(line))
        }
        if line.contains("Heating failed") || line.contains("Printer halted") || line.contains("MINTEMP") {
            powerWarning = "The printer stopped itself because a heater didn't warm up. Check that the printer's power switch is on, then switch it off and on again (or press its reset button) before printing."
        }

        if line.contains("T:") {
            parseTemperatures(line)
        }
        if let range = line.range(of: "SD printing byte ") {
            let nums = line[range.upperBound...].split(separator: "/")
            if nums.count == 2, let b = Int(nums[0].trimmingCharacters(in: .whitespaces)),
               let t = Int(nums[1].trimmingCharacters(in: .whitespaces)) {
                updateSD(byte: b, total: t)
            }
        } else if line.contains("Not SD printing") {
            lastSDUpdate = Date()
            if hostJob?.isActive == true { return } // streaming, not an SD print
            if isPrinting {
                isPrinting = false
                if !finished {
                    junctionSDJob = nil
                    recordHistory(.stopped)
                    printerEvent(.stopped)
                }
            }
        } else if line.contains("Done printing file") {
            if let t = sdTotal { sdByte = t }
            markFinished()
        }
    }

    private func parseTemperatures(_ line: String) {
        if let (cur, target) = reading(after: "T:", in: line) {
            nozzleTemp = cur
            nozzleTarget = target
        }
        if let (cur, target) = reading(after: "B:", in: line) {
            bedTemp = cur
            bedTarget = target
        }
        lastTempUpdate = Date()
        checkHeaters()
        if let n = nozzleTemp, let b = bedTemp {
            tempHistory.append(TempSample(time: Date(), nozzle: n, bed: b))
            if tempHistory.count > 450 { tempHistory.removeFirst(tempHistory.count - 450) } // ~15 min at 2 s
        }
    }

    // MARK: - Power check

    /// With the printer switched off, the board still runs on the USB cable's 5 V, so it
    /// answers normally but its heaters can't warm. When a heater is set well above its
    /// temperature and hasn't risen `heaterMinRise` °C within `heaterGrace` seconds, Junction
    /// says the power looks off, turns the heaters off (so nothing heats unexpectedly when
    /// power comes back) and stops any print that was waiting to heat.
    private func checkHeaters(now: Date = Date()) {
        let heaters: [(key: String, name: String, cur: Double?, target: Double?)] = [
            ("nozzle", "nozzle", nozzleTemp, nozzleTarget), ("bed", "bed", bedTemp, bedTarget),
        ]
        for h in heaters {
            guard let cur = h.cur, let target = h.target, target > 40, target > cur + 8 else {
                heaterWatch[h.key] = nil
                continue
            }
            guard let watch = heaterWatch[h.key] else {
                heaterWatch[h.key] = (now, cur)
                continue
            }
            if cur - watch.startTemp >= Self.heaterMinRise {
                // Warming up as it should; check the next stretch from here.
                heaterWatch[h.key] = (now, cur)
                powerWarning = nil
            } else if now.timeIntervalSince(watch.start) > Self.heaterGrace, powerWarning == nil {
                heaterWatch = [:]
                powerLooksOff(heater: h.name, target: target, cur: cur)
            }
        }
    }

    /// M104/M140/M109/M190 with a temperature above zero.
    static func isHeatCommand(_ command: String) -> Bool {
        let parts = command.uppercased().split(separator: " ")
        guard let code = parts.first, ["M104", "M140", "M109", "M190"].contains(String(code)) else { return false }
        return parts.dropFirst().contains { p in
            (p.hasPrefix("S") || p.hasPrefix("R")) && (Double(p.dropFirst()) ?? 0) > 0
        }
    }

    /// Lines Marlin prints as it boots. After a brown-out the first line is often garbled,
    /// so "start" may arrive with junk in front of it.
    static func isBootLine(_ line: String) -> Bool {
        line.hasSuffix("start") && line.count < 40
            || line.contains("HMI_flag.language")
            || line.hasPrefix("echo:Marlin")
    }

    /// Marlin just booted (reset, power-cycle or brown-out). Auto-report settings were lost,
    /// and a reboot right after a heat command means the heaters can't get power.
    private func boardRebooted(now: Date = Date()) {
        if let last = lastBootSeenAt, now.timeIntervalSince(last) < 5 { return } // same boot
        lastBootSeenAt = now
        heaterWatch = [:]
        if let heat = lastHeatCommandAt, now.timeIntervalSince(heat) < Self.rebootAfterHeatWindow {
            lastHeatCommandAt = nil
            powerLooksOff(heater: nil, target: nil, cur: nil)
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.connection == .connected else { return }
            self.requestAutoReports()
        }
    }

    private func powerLooksOff(heater: String?, target: Double?, cur: Double?) {
        let wasPrinting = jobActive || hostJob?.isActive == true
        let stopped = "Junction turned the heaters off\(wasPrinting ? " and stopped the print" : ""). Switch the printer on and try again."
        if let heater, let target, let cur {
            powerWarning = "The printer's power looks off. The \(heater) was set to \(Int(target))° but is still at \(Int(cur))° after \(Int(Self.heaterGrace)) seconds, so the board is probably running on USB power only. \(stopped)"
            appendConsoleNote("Power check: the \(heater) didn't warm up (target \(Int(target))°, still \(Int(cur))°)")
        } else {
            powerWarning = "The printer's power looks off. The printer restarted as soon as it was asked to heat, which happens when the board is running on USB power only and the heaters can't get power. \(stopped)"
            appendConsoleNote("Power check: the printer restarted right after a heat command")
        }
        if hostJob?.isActive == true {
            recordHistory(.failed, note: "The printer's power looked off")
            if hostJob?.mode == .stream { cancelQueueJob() }
        } else if jobActive {
            recordHistory(.failed, note: "The printer's power looked off")
            junctionSDJob = nil
            send("M108")   // break out of a heat-and-wait (handled at once by the emergency parser)
            send("M524")
            clearJobState()
        }
        send("M104 S0")
        send("M140 S0")
        printerEvent(.error(heater.map { "Printer power looks off: the \($0) isn't warming up." }
                            ?? "Printer power looks off: it restarted when asked to heat."))
    }

    /// Parses "T:205.1 /205.0" → (205.1, 205.0)
    private func reading(after key: String, in line: String) -> (Double, Double?)? {
        guard let r = line.range(of: key) else { return nil }
        let rest = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
        let parts = rest.split(separator: " ", omittingEmptySubsequences: true)
        guard let first = parts.first, let cur = Double(first) else { return nil }
        var target: Double?
        if parts.count > 1, parts[1].hasPrefix("/") {
            target = Double(parts[1].dropFirst())
        } else if parts.count > 1, parts[1] == "/", parts.count > 2 {
            target = Double(parts[2])
        }
        return (cur, target)
    }

    func updateSD(byte: Int, total: Int) {
        lastSDUpdate = Date()
        if sdTotal != total || (finished && byte < total) {
            // New or different print: reset timing
            firstObservation = nil
            speedFactor = 1
            finished = false
            finishedAt = nil
            totalPrintSeconds = nil
            watchStart = nil
            measuredStart = nil
            historyLogged = false
        }
        if watchStart == nil {
            watchStart = (Date(), byte)
            if total > 0, Double(byte) / Double(total) < 0.02 { measuredStart = Date() }
        }
        sdByte = byte
        sdTotal = total
        if file?.totalBytes != total { autoMatchFile() }
        if fileFollowsApproximately, approximateNoteTotal != total, let file {
            approximateNoteTotal = total
            let expected = sdMap.map { $0.prepared.sdBytes } ?? file.totalBytes
            appendConsoleNote("The print on the card is \(total.formatted()) bytes; Junction expected \(expected.formatted()). Following it by progress.")
        }
        isPrinting = byte < total
        updateSpeedFactor()
        if byte >= total && !finished { markFinished() }
    }

    private func markFinished(notify: Bool = true) {
        guard !finished else { return }
        finished = true
        isPrinting = false
        finishedAt = Date()
        if let start = watchStart, let total = sdTotal, total > 0, Double(start.byte) / Double(total) < 0.02 {
            // Watched (nearly) from the start: measured time.
            totalPrintSeconds = Date().timeIntervalSince(start.date)
        } else if fileMatchesPrint, let est = file?.estimatedTotalSeconds {
            totalPrintSeconds = est * speedFactor
        } else {
            totalPrintSeconds = nil
        }
        if notify {
            recordHistory(.finished)
            printerEvent(.finished)
        }
        deleteFinishedSDFileIfWanted()
        if notify { uploadNextAfterPrintIfWanted() }
    }

    // MARK: - History

    /// Adds the print that just ended to the history (once per print, never for a
    /// simulation). A finished queue print also moves to the done folder.
    func recordHistory(_ outcome: PrintRecord.Outcome, note: String? = nil) {
        guard !historyLogged, connection != .simulating, let total = sdTotal, total > 0 else { return }
        historyLogged = true
        PrintHistory.clearCheckpoint()
        var record = makeRecord(outcome, note: note)
        let queueItem = currentQueueItemID.flatMap { id in PrintQueue.shared.items.first { $0.id == id } }
        if outcome == .finished, let item = queueItem,
           UserDefaults.standard.object(forKey: "moveFinishedToDone") as? Bool ?? true,
           let moved = PrintHistory.moveToDone(item) {
            record.gcodePath = moved.path
            if file?.url == PrintQueue.shared.url(of: item) {
                UserDefaults.standard.set(moved.path, forKey: Keys.lastFile)
            }
        }
        currentQueueItemID = nil
        PrintHistory.shared.add(record)
        if outcome == .finished { RatingPrompt.printSucceeded() }
    }

    /// Saves where a USB print has got to, every few seconds. A USB print stops if Junction
    /// quits or crashes, so on the next launch this becomes a history entry that says which
    /// layer and height it reached (what a manual resume needs).
    func checkpointStream(now: Date = Date()) {
        guard hostJob?.mode == .stream, !historyLogged, now.timeIntervalSince(lastCheckpoint) > 10 else { return }
        lastCheckpoint = now
        var record = makeRecord(.failed, note: nil)
        record.endedAt = now
        let layer = record.layersDone ?? 0
        let z = file.flatMap { f in layer >= 1 && layer <= f.layerHeights.count ? f.layerHeights[layer - 1] : nil }
        record.note = "Junction closed during this USB print, so it stopped. "
            + (layer > 0 ? "It was on layer \(layer)" + (z.map { String(format: " (Z %.2f mm)", $0) } ?? "") + "."
                         : "It hadn't started the first layer.")
        PrintHistory.saveCheckpoint(record)
    }

    private func makeRecord(_ outcome: PrintRecord.Outcome, note: String?) -> PrintRecord {
        let now = Date()
        let matched = file != nil && fileMatchesPrint ? file : nil
        let queueItem = currentQueueItemID.flatMap { id in PrintQueue.shared.items.first { $0.id == id } }
        let name = matched?.name.replacingOccurrences(of: ".gcode", with: "")
            ?? queueItem?.name ?? junctionSDJob?.name ?? "Print from the SD card"
        return PrintRecord(
            id: UUID(), name: name,
            startedAt: startedAt ?? now, endedAt: now, startMeasured: measuredStart != nil,
            outcome: outcome,
            method: hostJob?.mode == .stream ? "USB" : "SD card",
            progress: outcome == .finished ? 1 : (progress ?? 0),
            layersDone: matched != nil ? snapshot.map { max($0.layer, 0) } : nil,
            layers: matched?.layerCount,
            estimatedSeconds: matched?.estimatedTotalSeconds,
            filamentG: matched != nil ? filamentUsedG : nil,
            filamentMM: matched != nil ? filamentUsedMM : nil,
            gcodePath: matched?.url.path ?? queueItem.map { PrintQueue.shared.url(of: $0).path },
            note: note)
    }

    // MARK: - Events (notifications hook in here)

    enum PrinterEvent {
        case finished
        case stopped
        case connectionLost(String)
        case error(String)
    }

    private func printerEvent(_ event: PrinterEvent) {
        onEvent?(event)
    }

    @ObservationIgnored var onEvent: ((PrinterEvent) -> Void)?

    /// Compares wall-clock time with the slicer's estimate since we started
    /// watching, so the ETA reflects how fast this printer actually runs.
    private func updateSpeedFactor(now: Date = Date()) {
        guard let file, let total = file.estimatedTotalSeconds, let rem = snapshot?.slicerRemainingSeconds else { return }
        let slicerElapsed = total - rem
        guard let first = firstObservation else {
            firstObservation = (now, slicerElapsed)
            return
        }
        let slicerDelta = slicerElapsed - first.slicerElapsed
        let wallDelta = now.timeIntervalSince(first.date)
        if slicerDelta > 120 && wallDelta > 0 {
            speedFactor = min(3, max(0.5, wallDelta / slicerDelta))
        }
    }

    private func appendConsole(_ line: String) {
        consoleLines.append(line)
        if consoleLines.count > 1000 { consoleLines.removeFirst(consoleLines.count - 1000) }
    }

    // MARK: - G-code file

    /// Looks in the watch folder for a .gcode file the same size as the SD job and loads it.
    /// Throttled, because it runs on every progress report while nothing matches.
    func autoMatchFile() {
        guard let total = sdTotal, file == nil || !fileMatchesPrint else { return }
        guard Date().timeIntervalSince(lastAutoMatch) > 15 else { return }
        lastAutoMatch = Date()
        // A file from the queue: uploaded by Junction, or copied to a card on the Mac.
        if matchQueueItem(sdTotal: total) { return }
        let folder = matchFolder
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return }
        let gcodeExtensions: Set<String> = ["gcode", "gco", "g"]
        let matches = items.compactMap { url -> (URL, Date)? in
            guard gcodeExtensions.contains(url.pathExtension.lowercased()),
                  let v = try? url.resourceValues(forKeys: Set(keys)),
                  v.isRegularFile == true, v.fileSize == total else { return nil }
            return (url, v.contentModificationDate ?? .distantPast)
        }
        // Several files of exactly the same size is unlikely; prefer the newest.
        guard let best = matches.max(by: { $0.1 < $1.1 }) else { return }
        loadFile(best.0) { [weak self] ok in self?.fileWasAutoMatched = ok }
    }

    /// Reads a G-code file in the background so the window stays responsive, then shows
    /// it. `completion` gets whether it loaded. A file read recently comes from the cache.
    func loadFile(_ url: URL, completion: ((Bool) -> Void)? = nil) {
        if loadingURL == url { return }
        loadingURL = url
        loadingFileName = url.lastPathComponent
        let scoped = url.startAccessingSecurityScopedResource()
        Task.detached(priority: .userInitiated) {
            let result = Result { try GCodeFile.load(url: url) }
            if scoped { url.stopAccessingSecurityScopedResource() }
            await MainActor.run {
                let model = PrinterModel.shared
                guard model.loadingURL == url else { return } // a newer file was asked for
                model.loadingURL = nil
                model.loadingFileName = nil
                switch result {
                case .success(let parsed):
                    model.file = parsed
                    model.fileError = nil
                    model.fileWasAutoMatched = false
                    UserDefaults.standard.set(url.path, forKey: Keys.lastFile)
                    model.firstObservation = nil
                    model.speedFactor = 1
                    completion?(true)
                case .failure(let error):
                    model.fileError = error.localizedDescription
                    completion?(false)
                }
            }
        }
    }

    // MARK: - Simulation (no printer needed)

    /// Plays the loaded file back at `speed`× real time using the slicer's own timing.
    func startSimulation(speed: Double = 60) {
        guard let file, let total = file.estimatedTotalSeconds, total > 0 else { return }
        guard !(connection == .connected && isPrinting) else { return } // never while a real print runs
        let wasConnected = connection == .connected
        disconnect()
        // Reconnect to the printer when the simulation ends.
        resumeAfterSimulation = wasConnected
        connection = .simulating
        sdTotal = file.totalBytes
        sdByte = 0
        finished = false
        finishedAt = nil
        totalPrintSeconds = nil
        watchStart = (Date(), 0)
        isPrinting = true
        firstObservation = nil
        speedFactor = 1
        tempHistory.removeAll()
        let startedAt = Date()
        simTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let simElapsed = Date().timeIntervalSince(startedAt) * speed
                let byte = self.byteFor(slicerElapsed: simElapsed, in: file)
                self.sdByte = byte
                self.nozzleTemp = 205 + Double.random(in: -0.6...0.6)
                self.nozzleTarget = 205
                self.bedTemp = 60 + Double.random(in: -0.3...0.3)
                self.bedTarget = 60
                self.tempHistory.append(TempSample(time: Date(), nozzle: self.nozzleTemp!, bed: self.bedTemp!))
                if self.tempHistory.count > 450 { self.tempHistory.removeFirst() }
                if byte >= file.totalBytes {
                    self.simTimer?.invalidate()
                    self.simTimer = nil
                    self.connection = .disconnected
                    // Report the slicer's time, not the sped-up wall time.
                    self.watchStart = nil
                    self.markFinished(notify: false)
                    if self.resumeAfterSimulation {
                        // Leave the finished state on screen briefly, then go back to the printer.
                        Task { @MainActor [weak self] in
                            try? await Task.sleep(for: .seconds(10))
                            guard let self, self.resumeAfterSimulation, self.connection == .disconnected else { return }
                            self.resumeAfterSimulation = false
                            self.clearJobState()
                            self.connect()
                        }
                    }
                }
            }
        }
    }

    func stopSimulation() {
        let wasRunning = simTimer != nil
        simTimer?.invalidate()
        simTimer = nil
        if connection == .simulating { connection = .disconnected }
        if wasRunning && resumeAfterSimulation {
            resumeAfterSimulation = false
            clearJobState()
            connect()
        }
    }

    /// Forgets the simulated job so the real printer's reports start from a clean slate.
    func clearJobState() {
        measuredStart = nil
        historyLogged = false
        sdByte = nil
        sdTotal = nil
        isPrinting = false
        finished = false
        finishedAt = nil
        totalPrintSeconds = nil
        watchStart = nil
        tempHistory.removeAll()
    }

    /// Binary search over byte offsets for the point where the slicer's elapsed time reaches `slicerElapsed`.
    private func byteFor(slicerElapsed: Double, in file: GCodeFile) -> Int {
        guard let total = file.estimatedTotalSeconds else { return 0 }
        if slicerElapsed >= total { return file.totalBytes }
        var lo = 0, hi = file.totalBytes
        while hi - lo > 64 {
            let mid = (lo + hi) / 2
            let rem = file.snapshot(atByte: mid).slicerRemainingSeconds ?? total
            if total - rem < slicerElapsed { lo = mid } else { hi = mid }
        }
        return hi
    }
}
