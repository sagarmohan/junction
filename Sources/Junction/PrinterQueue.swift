import Foundation
import AppKit

/// Maps positions in a file Junction uploaded to the SD card (comments stripped, so smaller)
/// back to the original G-code, so layer, time and the 3D view still follow the print.
struct SDByteMap {
    let sdTotal: Int
    let prepared: PreparedGCode

    func matches(file: GCodeFile, sdTotal total: Int) -> Bool {
        total == sdTotal && file.totalBytes == prepared.sourceBytes
    }
}

/// How a queued print gets to the printer.
enum QueuePrintMethod: String, CaseIterable, Identifiable {
    /// Default: write the file to the printer's SD card over USB, then print it from there.
    case uploadAndPrint
    /// Write it to the printer's SD card without starting it.
    case uploadOnly
    /// Send it line by line over USB; the Mac must stay on and connected.
    case stream

    var id: String { rawValue }
    var title: String {
        switch self {
        case .uploadAndPrint: return "Upload to SD and print"
        case .uploadOnly: return "Upload to SD only"
        case .stream: return "Print over USB"
        }
    }
}

/// Printing from the queue. Every command here is sent only after Sagar presses a button
/// and confirms; Claude can add files to the queue but can't start anything.
extension PrinterModel {
    /// The printer is connected, idle and not busy with an upload.
    var canPrintFromQueue: Bool {
        connection == .connected && !jobActive && hostJob?.isActive != true
    }

    var queueBlockReason: String? {
        switch connection {
        case .connected: break
        case .simulating: return "Stop the simulation first."
        default: return "Connect to the printer first."
        }
        if hostJob?.isActive == true { return hostJob?.mode.isUpload == true ? "An upload is in progress." : "A print is running over USB." }
        if jobActive { return "The printer is busy with a print." }
        return nil
    }

    var isStreaming: Bool { hostJob?.isActive == true && hostJob?.mode == .stream }

    /// Starts uploading or streaming a queue item. Throws if the file can't be sent.
    func startQueuePrint(_ item: QueueItem, method: QueuePrintMethod) throws {
        guard canPrintFromQueue else { throw QueuePrintError.busy(queueBlockReason ?? "The printer isn't ready.") }
        let queue = PrintQueue.shared
        let url = queue.url(of: item)
        let prepared = try PreparedGCode.load(url: url)

        let mode: HostJob.Mode
        switch method {
        case .stream:
            mode = .stream
        case .uploadAndPrint, .uploadOnly:
            if let i = prepared.firstUploadBreaker {
                throw QueuePrintError.cantUpload("Command \(i + 1) (\(prepared.commands[i])) contains \"M29\", which Marlin reads as the end of an upload. Print this one over USB instead.")
            }
            let name = PrintQueue.sdFileName(for: item.name, taken: Set(sdFiles.map { $0.name.uppercased() }))
            mode = .upload(sdName: name, thenPrint: method == .uploadAndPrint)
        }

        let job = HostJob(mode: mode, itemID: item.id, name: item.name, prepared: prepared)
        job.write = { [weak self] line in self?.writeRaw(line) }
        if mode == .stream {
            // Follow the stream like an SD print: the dashboard and 3D view track the last line the printer took.
            clearJobState()
            loadFile(url)
            sdMap = nil
            var lastUpdate = Date.distantPast
            job.onProgress = { [weak self] index in
                let now = Date()
                guard now.timeIntervalSince(lastUpdate) > 0.5 else { return }
                lastUpdate = now
                self?.updateSD(byte: prepared.sourceEnds[index], total: prepared.sourceBytes)
            }
            updateSD(byte: 0, total: prepared.sourceBytes)
        }
        job.onEnd = { [weak self, weak job] phase in
            guard let self, let job else { return }
            self.queueJobEnded(job, phase: phase, url: url)
        }
        hostJob = job
        currentQueueItemID = item.id
        appendConsoleNote(mode == .stream
            ? "Printing \(item.name) over USB (\(prepared.commands.count.formatted()) lines)"
            : "Uploading \(item.name) to the SD card as \(PrintQueue.sdName(of: mode) ?? "")")
        job.start()
    }

    private func queueJobEnded(_ job: HostJob, phase: HostJob.Phase, url: URL) {
        let queue = PrintQueue.shared
        switch (job.mode, phase) {
        case (.stream, .done):
            updateSD(byte: job.prepared.sourceBytes, total: job.prepared.sourceBytes)
            queue.update(job.itemID) { $0.lastPrintedAt = Date() }
            appendConsoleNote("USB print finished")
        case (.stream, .cancelled):
            // Stop the moves already queued at once (M410 is handled by the emergency parser,
            // which this firmware has), then heaters and fan off, lift clear, motors off.
            writeRaw("M410")
            for c in ["M104 S0", "M140 S0", "M107", "G91", "G1 Z10 F600", "G90", "M84"] { send(c) }
            recordHistory(.stopped)
            clearJobState()
            appendConsoleNote("USB print stopped")
            onEvent?(.stopped)
        case (.stream, .failed(let reason)):
            recordHistory(.failed, note: reason)
            isPrinting = false
            appendConsoleNote("USB print failed: \(reason)")
            onEvent?(.error("USB print stopped: \(reason)"))
        case (.upload(let sdName, let thenPrint), .done):
            SDFile.rememberUpload(sdName)
            queue.update(job.itemID) {
                $0.sdName = sdName
                $0.sdBytes = job.prepared.sdBytes
                if thenPrint { $0.lastPrintedAt = Date() }
            }
            sdMap = SDByteMap(sdTotal: job.prepared.sdBytes, prepared: job.prepared)
            appendConsoleNote("Saved \(sdName) to the SD card" + (thenPrint ? " and started it" : ""))
            if thenPrint {
                clearJobState()
                junctionSDJob = (sdName, job.prepared.sdBytes)
                loadFile(url)
            }
            listSDFiles()
        case (.upload(let sdName, _), .cancelled), (.upload(let sdName, _), .failed):
            // Close and delete the partial file.
            send("M29")
            send("M30 \(sdName)")
            if case .failed(let reason) = phase {
                appendConsoleNote("Upload failed: \(reason)")
                onEvent?(.error("Upload to the SD card failed: \(reason)"))
            } else {
                appendConsoleNote("Upload cancelled")
            }
        default:
            break
        }
        if connection == .connected { requestAutoReports() }
    }

    func pauseQueueStream() {
        guard isStreaming else { return }
        hostJob?.pause()
        isPrinting = false
    }

    func resumeQueueStream() {
        guard hostJob?.phase == .paused else { return }
        hostJob?.resume()
        isPrinting = true
    }

    func cancelQueueJob() {
        hostJob?.cancel()
    }

    /// Loads the queue item this SD print came from, if there is one. Returns true if it did.
    func matchQueueItem(sdTotal total: Int) -> Bool {
        let queue = PrintQueue.shared
        if let item = queue.itemUploaded(sdBytes: total) {
            let url = queue.url(of: item)
            guard let prepared = try? PreparedGCode.load(url: url), prepared.sdBytes == total else { return false }
            currentQueueItemID = item.id
            sdMap = SDByteMap(sdTotal: total, prepared: prepared)
            loadFile(url) { [weak self] ok in self?.fileWasAutoMatched = ok }
            return true
        }
        if let item = queue.item(bytes: total) {
            currentQueueItemID = item.id
            loadFile(queue.url(of: item)) { [weak self] ok in self?.fileWasAutoMatched = ok }
            return true
        }
        return false
    }

    func appendConsoleNote(_ text: String) {
        consoleLines.append("• \(text)")
    }
}

enum QueuePrintError: LocalizedError {
    case busy(String)
    case cantUpload(String)
    var errorDescription: String? {
        switch self {
        case .busy(let s), .cantUpload(let s): return s
        }
    }
}

// MARK: - SD card names and cards in the Mac

extension PrintQueue {
    /// An 8.3 name for Marlin's M28, which can't write long file names: "Cable clip x4" → "CABLECLI.GCO".
    static func sdFileName(for name: String, taken: Set<String>) -> String {
        let letters = name.uppercased().unicodeScalars.filter { $0.isASCII && CharacterSet.alphanumerics.contains($0) }
        var base = String(String(letters).prefix(8))
        if base.isEmpty { base = "PRINT" }
        var candidate = "\(base).GCO"
        var n = 1
        while taken.contains(candidate) {
            let suffix = String(n)
            candidate = "\(base.prefix(8 - suffix.count))\(suffix).GCO"
            n += 1
        }
        return candidate
    }

    static func sdName(of mode: HostJob.Mode) -> String? {
        if case .upload(let name, _) = mode { return name }
        return nil
    }

    /// SD cards (FAT or exFAT, removable or external) mounted on this Mac, e.g. in a USB reader.
    static func mountedCards() -> [URL] {
        let keys: [URLResourceKey] = [.volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey,
                                      .volumeLocalizedFormatDescriptionKey, .volumeIsReadOnlyKey]
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return volumes.filter { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.volumeIsReadOnly != true else { return false }
            let format = (v.volumeLocalizedFormatDescription ?? "").lowercased()
            let isFAT = format.contains("ms-dos") || format.contains("fat") || format.contains("exfat")
            let external = v.volumeIsRemovable == true || v.volumeIsEjectable == true || v.volumeIsInternal == false
            return isFAT && external
        }
    }

    /// Copies an item's file onto a card mounted on the Mac. The file is unchanged, so when
    /// the card goes in the printer Junction recognises the print by its size.
    func copy(_ item: QueueItem, toCard volume: URL, eject: Bool) throws -> URL {
        let safe: [Character] = item.name.unicodeScalars.map { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "-") ? Character(scalar) : "_"
        }
        var base = String(safe).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        if base.isEmpty { base = "print" }
        base = String(base.prefix(40))
        var dest = volume.appendingPathComponent("\(base).gcode")
        var n = 2
        while FileManager.default.fileExists(atPath: dest.path) {
            dest = volume.appendingPathComponent("\(base)_\(n).gcode")
            n += 1
        }
        try FileManager.default.copyItem(at: url(of: item), to: dest)
        if eject {
            try NSWorkspace.shared.unmountAndEjectDevice(at: volume)
        }
        return dest
    }
}
