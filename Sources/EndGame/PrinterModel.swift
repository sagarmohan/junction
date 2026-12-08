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
    case failed(String)

    var label: String {
        switch self {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .simulating: return "Simulating"
        case .failed(let msg): return msg
        }
    }
}

@MainActor
@Observable
final class PrinterModel {
    // Connection
    var ports: [String] = []
    var selectedPort: String?
    var connection: ConnectionState = .disconnected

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
    var lastPrinterLine = ""
    var consoleLines: [String] = []

    // Loaded G-code
    var file: GCodeFile?
    var fileError: String?

    // Timing
    @ObservationIgnored private var firstObservation: (date: Date, slicerElapsed: Double)?
    private(set) var speedFactor: Double = 1.0

    @ObservationIgnored private var port: SerialPort?
    @ObservationIgnored private var pollTimer: Timer?
    @ObservationIgnored private var simTimer: Timer?
    @ObservationIgnored private var lastTempUpdate = Date.distantPast
    @ObservationIgnored private var lastSDUpdate = Date.distantPast

    init() {
        refreshPorts()
    }

    // MARK: - Derived values

    var progress: Double? {
        guard let byte = sdByte, let total = sdTotal, total > 0 else { return nil }
        return min(1, max(0, Double(byte) / Double(total)))
    }

    var fileMatchesPrint: Bool {
        guard let file, let total = sdTotal else { return true }
        return file.totalBytes == total
    }

    var snapshot: GCodeFile.Snapshot? {
        guard let file, let byte = sdByte, fileMatchesPrint else { return nil }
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

    var finishTime: Date? {
        remainingSeconds.map { Date().addingTimeInterval($0) }
    }

    var filamentUsedMM: Double? { snapshot?.filamentMM }

    var filamentUsedG: Double? {
        guard let mm = filamentUsedMM, let perMM = file?.filamentGramsPerMM else { return nil }
        return mm * perMM
    }

    // MARK: - Connection

    func refreshPorts() {
        ports = SerialPort.availablePorts()
        if selectedPort == nil || !(ports.contains(selectedPort ?? "")) {
            selectedPort = ports.first
        }
    }

    func connect() {
        guard let path = selectedPort else { return }
        disconnect()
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
        // Give the board a moment in case opening the port reset it, then ask
        // Marlin to report temperatures every 2 s and SD progress every 3 s.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.connection == .connected else { return }
            self.send("M155 S2")
            self.send("M27 S3")
            self.send("M105")
            self.send("M27")
        }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollIfQuiet() }
        }
    }

    func disconnect() {
        stopSimulation()
        pollTimer?.invalidate()
        pollTimer = nil
        port?.close()
        port = nil
        if connection != .disconnected { connection = .disconnected }
    }

    func send(_ command: String) {
        port?.send(command)
        appendConsole("→ \(command)")
    }

    private func portClosed(reason: String) {
        pollTimer?.invalidate()
        pollTimer = nil
        port = nil
        connection = .failed(reason)
    }

    /// Fallback for firmware without auto-reporting.
    private func pollIfQuiet() {
        guard connection == .connected else { return }
        if Date().timeIntervalSince(lastTempUpdate) > 6 { port?.send("M105") }
        if Date().timeIntervalSince(lastSDUpdate) > 8 { port?.send("M27") }
    }

    // MARK: - Marlin output parsing

    private func handle(line: String) {
        lastPrinterLine = line
        appendConsole(line)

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
            if isPrinting { isPrinting = false }
        } else if line.contains("Done printing file") {
            finished = true
            isPrinting = false
            if let t = sdTotal { sdByte = t }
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
        if let n = nozzleTemp, let b = bedTemp {
            tempHistory.append(TempSample(time: Date(), nozzle: n, bed: b))
            if tempHistory.count > 450 { tempHistory.removeFirst(tempHistory.count - 450) } // ~15 min at 2 s
        }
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

    private func updateSD(byte: Int, total: Int) {
        lastSDUpdate = Date()
        if sdTotal != total {
            // New or different print: reset timing
            firstObservation = nil
            speedFactor = 1
            finished = false
        }
        sdByte = byte
        sdTotal = total
        isPrinting = byte < total
        updateSpeedFactor()
    }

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
        if consoleLines.count > 300 { consoleLines.removeFirst(consoleLines.count - 300) }
    }

    // MARK: - G-code file

    func loadFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            file = try GCodeFile.load(url: url)
            fileError = nil
            firstObservation = nil
            speedFactor = 1
        } catch {
            fileError = error.localizedDescription
        }
    }

    // MARK: - Simulation (no printer needed)

    /// Plays the loaded file back at `speed`× real time using the slicer's own timing.
    func startSimulation(speed: Double = 60) {
        guard let file, let total = file.estimatedTotalSeconds, total > 0 else { return }
        disconnect()
        connection = .simulating
        sdTotal = file.totalBytes
        sdByte = 0
        finished = false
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
                    self.finished = true
                    self.isPrinting = false
                    self.stopSimulation()
                    self.connection = .disconnected
                }
            }
        }
    }

    func stopSimulation() {
        simTimer?.invalidate()
        simTimer = nil
        if connection == .simulating { connection = .disconnected }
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
