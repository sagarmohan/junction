import Foundation
import Observation

/// G-code ready to send over USB: comments and blank lines removed, spaces collapsed.
/// Keeps where each command came from in the original file, so progress maps back to it.
struct PreparedGCode: Sendable {
    let commands: [String]
    /// Byte offset just past the original line of each command.
    let sourceEnds: [Int]
    let sourceBytes: Int
    /// Offset of each command in the file Marlin writes for an M28 upload (each command + "\r\n").
    let sdStarts: [Int]
    let sdBytes: Int

    /// Marlin's command buffer is 96 bytes including "N123456 " and "*123".
    static let maxCommandLength = 80

    enum PrepareError: LocalizedError {
        case tooLong(line: Int)
        case empty
        var errorDescription: String? {
            switch self {
            case .tooLong(let line): return "Line \(line) is longer than Marlin accepts over USB."
            case .empty: return "The file has no G-code commands."
            }
        }
    }

    static func load(url: URL) throws -> PreparedGCode {
        try prepare(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    static func prepare(data: Data) throws -> PreparedGCode {
        var commands: [String] = []
        var ends: [Int] = []
        var sdStarts: [Int] = []
        var sd = 0
        var tooLong: Int?
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            var lineStart = 0
            var lineNumber = 0
            var buf: [UInt8] = []
            buf.reserveCapacity(128)
            func finishLine(end: Int) {
                lineNumber += 1
                // Up to the comment, trimmed, runs of spaces and tabs collapsed to one space.
                buf.removeAll(keepingCapacity: true)
                var space = false
                var i = lineStart
                while i < end {
                    let c = bytes[i]
                    if c == 0x3B { break }                       // ;
                    if c == 0x20 || c == 0x09 || c == 0x0D {     // space, tab, CR
                        space = !buf.isEmpty
                    } else {
                        if space { buf.append(0x20); space = false }
                        buf.append(c)
                    }
                    i += 1
                }
                guard !buf.isEmpty else { return }
                if buf.count > maxCommandLength, tooLong == nil { tooLong = lineNumber }
                let command = String(decoding: buf, as: UTF8.self)
                commands.append(command)
                ends.append(end)
                sdStarts.append(sd)
                sd += buf.count + 2
            }
            for i in 0..<bytes.count where bytes[i] == 0x0A {
                finishLine(end: i)
                lineStart = i + 1
            }
            if lineStart < bytes.count { finishLine(end: bytes.count) }
        }
        if let tooLong { throw PrepareError.tooLong(line: tooLong) }
        guard !commands.isEmpty else { throw PrepareError.empty }
        return PreparedGCode(commands: commands, sourceEnds: ends.map { min($0 + 1, data.count) },
                             sourceBytes: data.count, sdStarts: sdStarts, sdBytes: sd)
    }

    /// Maps a byte position in the uploaded SD file back to the original file.
    func sourceOffset(forSDByte byte: Int) -> Int {
        guard byte < sdBytes, !sdStarts.isEmpty else { return sourceBytes }
        var lo = 0, hi = sdStarts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if sdStarts[mid] <= byte { lo = mid } else { hi = mid - 1 }
        }
        return lo == 0 ? 0 : sourceEnds[lo - 1]
    }

    /// A command that Marlin would take as the end of an upload (it looks for "M29" anywhere).
    var firstUploadBreaker: Int? {
        commands.firstIndex { $0.uppercased().contains("M29") }
    }
}

/// Sends G-code to Marlin over USB with line numbers, checksums, resend handling and
/// `ok` flow control, one line in flight at a time. Used to stream a print, or to write a
/// file onto the printer's SD card (M28 … M29) and then print it from there.
///
/// PrinterModel feeds it every line the printer sends while it's active, and routes its own
/// commands through it, so nothing else writes to the port mid-job.
@MainActor
@Observable
final class HostJob {
    enum Mode: Equatable {
        case stream
        case upload(sdName: String, thenPrint: Bool)

        var isUpload: Bool { if case .upload = self { return true } else { return false } }
    }

    enum Phase: Equatable {
        case running, paused, done, failed(String), cancelled
    }

    let mode: Mode
    let itemID: UUID
    let name: String
    let prepared: PreparedGCode
    let startedAt = Date()
    private(set) var phase: Phase = .running
    /// Body commands the printer has acknowledged.
    private(set) var ackedCommands = 0
    private(set) var resends = 0

    var isActive: Bool { phase == .running || phase == .paused }
    var fraction: Double { prepared.commands.isEmpty ? 0 : Double(ackedCommands) / Double(prepared.commands.count) }
    /// Bytes of the original file done (streaming) or of the SD file written (upload).
    var bytesDone: Int {
        guard ackedCommands > 0 else { return 0 }
        if mode.isUpload {
            let i = ackedCommands - 1
            return prepared.sdStarts[i] + prepared.commands[i].utf8.count + 2
        }
        return prepared.sourceEnds[ackedCommands - 1]
    }
    var bytesTotal: Int { mode.isUpload ? prepared.sdBytes : prepared.sourceBytes }
    /// Upload speed so far, bytes per second.
    var bytesPerSecond: Double? {
        let t = Date().timeIntervalSince(startedAt)
        return t > 5 && bytesDone > 0 ? Double(bytesDone) / t : nil
    }
    var uploadSecondsLeft: Double? {
        guard mode.isUpload, let rate = bytesPerSecond else { return nil }
        return Double(bytesTotal - bytesDone) / rate
    }

    // Hooks set by PrinterModel.
    @ObservationIgnored var write: @MainActor (String) -> Void = { _ in }
    @ObservationIgnored var onProgress: @MainActor (Int) -> Void = { _ in }
    @ObservationIgnored var onEnd: @MainActor (Phase) -> Void = { _ in }

    // Script: prelude, then the file's commands, then the epilogue.
    private let prelude: [String]
    private let epilogue: [String]
    @ObservationIgnored private var cursor = 0
    @ObservationIgnored private var priority: [String] = []
    // Protocol state.
    @ObservationIgnored private var nextN = 0
    @ObservationIgnored private var inFlight: Int?
    @ObservationIgnored private var history: [Int: String] = [:]
    @ObservationIgnored private var bodyIndexForN: [Int: Int] = [:]
    @ObservationIgnored private var gateForN: [Int: Gate] = [:]
    @ObservationIgnored private var resendQueue: [Int] = []
    @ObservationIgnored private var okIsForResend = false
    @ObservationIgnored private var lastHeard = Date()
    @ObservationIgnored private var timeouts = 0
    @ObservationIgnored private var sawWritingToFile = false
    @ObservationIgnored private var sawDoneSaving = false
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var activity: NSObjectProtocol?

    /// A command whose `ok` is only good if Marlin also said something specific.
    private enum Gate { case fileOpenedForWriting, fileSaved }

    init(mode: Mode, itemID: UUID, name: String, prepared: PreparedGCode) {
        self.mode = mode
        self.itemID = itemID
        self.name = name
        self.prepared = prepared
        // M110 resets Marlin's line counter; M27 S0 pauses SD progress reports, which mean
        // nothing during a stream and would clutter an upload.
        var pre = ["M110 N0", "M27 S0"]
        var post: [String] = []
        switch mode {
        case .stream:
            post = ["M400"]                               // wait for the last moves to finish
        case .upload(let sdName, let thenPrint):
            pre.append("M28 \(sdName)")
            post = ["M29"]
            if thenPrint { post += ["M23 \(sdName)", "M24"] }
        }
        prelude = pre
        epilogue = post
    }

    private var scriptCount: Int { prelude.count + prepared.commands.count + epilogue.count }

    func start() {
        let reason = mode.isUpload ? "Uploading a print to the printer" : "Printing over USB"
        activity = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiated], reason: reason)
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkTimeout() }
        }
        lastHeard = Date()
        sendNext()
    }

    // MARK: - Control

    func pause() {
        guard phase == .running, mode == .stream else { return }
        phase = .paused
    }

    func resume() {
        guard phase == .paused else { return }
        phase = .running
        sendNext()
    }

    func cancel() {
        guard isActive else { return }
        end(.cancelled)
    }

    func fail(_ reason: String) {
        guard isActive else { return }
        end(.failed(reason))
    }

    /// A command from the app (temperature, speed…) to slip in before the next file line.
    /// Refused during an upload, where it would be written into the file.
    @discardableResult
    func sendPriority(_ command: String) -> Bool {
        guard isActive, mode == .stream else { return false }
        priority.append(command)
        sendNext()
        return true
    }

    // MARK: - Protocol

    private func frame(_ command: String, n: Int) -> String {
        let body = "N\(n) \(command)"
        let sum = body.utf8.reduce(UInt8(0)) { $0 ^ $1 }
        return "\(body)*\(sum)"
    }

    private func sendNext() {
        guard isActive, inFlight == nil else { return }
        if let n = resendQueue.first {
            resendQueue.removeFirst()
            if let line = history[n] {
                inFlight = n
                write(line)
                return
            }
        }
        if !priority.isEmpty {
            transmit(priority.removeFirst(), bodyIndex: nil)
            return
        }
        guard phase == .running else { return }
        guard cursor < scriptCount else {
            end(.done)
            return
        }
        let i = cursor
        cursor += 1
        if i < prelude.count {
            transmit(prelude[i], bodyIndex: nil)
        } else if i < prelude.count + prepared.commands.count {
            transmit(prepared.commands[i - prelude.count], bodyIndex: i - prelude.count)
        } else {
            transmit(epilogue[i - prelude.count - prepared.commands.count], bodyIndex: nil)
        }
    }

    private func transmit(_ command: String, bodyIndex: Int?) {
        let n = nextN
        nextN += 1
        let line = frame(command, n: n)
        history[n] = line
        if let bodyIndex { bodyIndexForN[n] = bodyIndex }
        if command.hasPrefix("M28 ") { gateForN[n] = .fileOpenedForWriting }
        if command == "M29" { gateForN[n] = .fileSaved }
        history[n - 300] = nil
        bodyIndexForN[n - 300] = nil
        inFlight = n
        lastHeard = Date()
        write(line)
    }

    /// Everything up to and including line `n` was accepted.
    private func acknowledged(through n: Int) {
        if let gate = gateForN.removeValue(forKey: n) {
            switch gate {
            case .fileOpenedForWriting where !sawWritingToFile:
                // Without this, the rest of the file would be run as commands, not saved.
                fail("The printer couldn't open the file on its SD card. Check the card is in and mounted (Control → Mount card).")
                return
            case .fileSaved where !sawDoneSaving:
                fail("The printer didn't confirm the file was saved.")
                return
            default: break
            }
        }
        if let i = bodyIndexForN[n], i + 1 > ackedCommands {
            ackedCommands = i + 1
            onProgress(i)
        }
    }

    /// Called with every line Marlin sends while the job is active.
    func received(_ line: String) {
        guard isActive else { return }
        lastHeard = Date()
        timeouts = 0
        let lower = line.lowercased()

        if lower.hasPrefix("resend:") || lower.hasPrefix("rs ") || lower.hasPrefix("rs:") {
            let digits = line.drop { !$0.isNumber }.prefix { $0.isNumber }
            guard let k = Int(digits) else { return }
            resends += 1
            if k > 0 { acknowledged(through: k - 1) }
            guard isActive else { return }
            resendQueue = (k..<nextN).filter { history[$0] != nil }
            if k < nextN && resendQueue.isEmpty {
                fail("The printer asked for line \(k) again, which Junction no longer has.")
                return
            }
            inFlight = nil
            okIsForResend = true
            return
        }
        if lower.hasPrefix("ok") {
            if okIsForResend {
                okIsForResend = false
            } else if let n = inFlight {
                inFlight = nil
                acknowledged(through: n)
            }
            sendNext()
            return
        }
        if lower.hasPrefix("writing to file") { sawWritingToFile = true; return }
        if lower.hasPrefix("done saving file") { sawDoneSaving = true; return }
        if line == "start" { fail("The printer restarted."); return }
        if lower.contains("open failed") && mode.isUpload && !sawWritingToFile {
            fail("The printer couldn't create the file on its SD card.")
            return
        }
        if lower.hasPrefix("error:") {
            // Line-number and checksum errors are followed by a Resend; anything else stops.
            let recoverable = ["line number", "checksum", "no line number", "format error"]
            if !recoverable.contains(where: { lower.contains($0) }) {
                fail(String(line.dropFirst(6)))
            }
            return
        }
        if line.hasPrefix("!!") { fail(line) }
        // busy: processing, temperatures and echo: lines just show the printer is alive.
    }

    /// No answer for 30 s: send the line again. Marlin ignores a line number it has already
    /// run and asks for the next one, so this can't run a command twice.
    private func checkTimeout() {
        guard isActive, let n = inFlight, Date().timeIntervalSince(lastHeard) > 30 else { return }
        timeouts += 1
        if timeouts > 4 {
            fail("The printer stopped answering.")
            return
        }
        lastHeard = Date()
        if let line = history[n] { write(line) }
    }

    private func end(_ result: Phase) {
        phase = result
        timer?.invalidate()
        timer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        if result == .done { ackedCommands = prepared.commands.count }
        onEnd(result)
    }
}
