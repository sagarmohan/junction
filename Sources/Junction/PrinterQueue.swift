import Foundation
import AppKit

/// Maps positions in a file Junction uploaded to the SD card (comments stripped, so smaller)
/// back to the original G-code, so layer, time and the 3D view still follow the print.
struct SDByteMap {
    let sdTotal: Int
    let prepared: PreparedGCode

    /// The card's copy can come out a little bigger or smaller than Junction worked out
    /// (how the firmware writes each line), so a size within 2% still counts as this file.
    func matches(file: GCodeFile, sdTotal total: Int) -> Bool {
        file.totalBytes == prepared.sourceBytes
            && (total == sdTotal || SDByteMap.isClose(total, prepared.sdBytes, tolerance: 0.02))
    }

    /// True when the card's size is exactly what Junction expected.
    func isExact(sdTotal total: Int) -> Bool { total == sdTotal || total == prepared.sdBytes }

    /// Maps the printer's position on the card back to the original file, scaling first
    /// when the card's copy isn't exactly the expected size.
    func sourceOffset(forSDByte byte: Int, sdTotal total: Int) -> Int {
        guard total > 0, total != prepared.sdBytes else { return prepared.sourceOffset(forSDByte: byte) }
        let scaled = Int((Double(byte) / Double(total) * Double(prepared.sdBytes)).rounded())
        return prepared.sourceOffset(forSDByte: min(scaled, prepared.sdBytes))
    }

    static func isClose(_ a: Int, _ b: Int, tolerance: Double) -> Bool {
        guard a > 0, b > 0 else { return false }
        return Double(abs(a - b)) <= Double(max(a, b)) * tolerance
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
        case .uploadAndPrint: return "Put on card and print"
        case .uploadOnly: return "Put on card"
        case .stream: return "Print over USB"
        }
    }
}

/// Printing from the queue. Every command here is sent only after the user presses a button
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
        // Already on the card: print it from there, no copying; nothing to upload again.
        if cardFile(for: item) != nil {
            switch method {
            case .uploadAndPrint: try printFromCard(item); return
            case .uploadOnly: return
            case .stream: break
            }
        }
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
                self?.checkpointStream(now: now)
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
            // Show it on the card straight away; the M20 refresh below confirms it.
            if !sdFiles.contains(where: { $0.name.uppercased() == sdName.uppercased() }),
               let f = SDFile(listLine: "\(sdName) \(job.prepared.sdBytes)") {
                sdFiles.append(f)
            }
            if thenPrint {
                clearJobState()
                junctionSDJob = (sdName, job.prepared.sdBytes)
                loadFile(url)
            } else if queue.uploadingAll {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.uploadNextWaiting() }
            }
            listSDFiles()
        case (.upload(let sdName, _), .cancelled), (.upload(let sdName, _), .failed):
            queue.uploadingAll = false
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
        if let item = queue.itemUploaded(sdBytes: total) ?? queue.itemUploaded(near: total) {
            let url = queue.url(of: item)
            guard let prepared = try? PreparedGCode.load(url: url),
                  SDByteMap.isClose(prepared.sdBytes, total, tolerance: 0.02) else { return false }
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

    // MARK: - The queue and the card together

    /// The file on the printer's card that this queue item was uploaded as, while the card
    /// still lists it (same 8.3 name, and the same size when both are known).
    func cardFile(for item: QueueItem) -> SDFile? {
        guard let name = item.sdName?.uppercased() else { return nil }
        return sdFiles.first {
            $0.name.uppercased() == name && ($0.size == nil || item.sdBytes == nil || $0.size == item.sdBytes)
        }
    }

    /// Queue items already on the card: Print starts them at once.
    var queueReadyOnCard: [QueueItem] { PrintQueue.shared.items.filter { cardFile(for: $0) != nil } }

    /// The IDs of the group `item` sits in (ready on the card, or waiting), in queue order.
    func queueGroupIDs(of item: QueueItem) -> [UUID] {
        (cardFile(for: item) != nil ? queueReadyOnCard : queueWaiting).map(\.id)
    }

    /// Queue items that still need to go on the card (or be streamed).
    var queueWaiting: [QueueItem] { PrintQueue.shared.items.filter { cardFile(for: $0) == nil } }

    /// Files on the card that no queue item accounts for, to print or clean up.
    var cardOnlyFiles: [SDFile] {
        let known = Set(PrintQueue.shared.items.compactMap { item in cardFile(for: item)?.name.uppercased() })
        return sdFiles.filter { !known.contains($0.name.uppercased()) }
    }

    /// Starts a queue item that's already on the card (M23 + M24), with no copying.
    func printFromCard(_ item: QueueItem) throws {
        guard canPrintFromQueue else { throw QueuePrintError.busy(queueBlockReason ?? "The printer isn't ready.") }
        guard let file = cardFile(for: item) else { throw QueuePrintError.cantUpload("“\(item.name)” isn't on the card any more. Put it on the card again.") }
        let url = PrintQueue.shared.url(of: item)
        startPrint(file)
        currentQueueItemID = item.id
        PrintQueue.shared.update(item.id) { $0.lastPrintedAt = Date() }
        if let prepared = try? PreparedGCode.load(url: url) {
            // The card's own size when it listed one, so the 3D view follows even if the
            // firmware wrote the file a few bytes bigger or smaller than expected.
            sdMap = SDByteMap(sdTotal: file.size ?? prepared.sdBytes, prepared: prepared)
        }
        loadFile(url)
        appendConsoleNote("Printing \(item.name) from the SD card (\(file.name))")
    }

    /// Puts every waiting item on the card, one after another, without printing any.
    func uploadAllToCard() {
        guard canPrintFromQueue, !queueWaiting.isEmpty else { return }
        PrintQueue.shared.uploadingAll = true
        uploadNextWaiting()
    }

    /// Uploads the first waiting item (no print). Stops the chain when nothing's left or it fails.
    func uploadNextWaiting() {
        let queue = PrintQueue.shared
        guard canPrintFromQueue, let next = queueWaiting.first else {
            queue.uploadingAll = false
            return
        }
        do {
            try startQueuePrint(next, method: .uploadOnly)
        } catch {
            queue.uploadingAll = false
            appendConsoleNote("Couldn't put \(next.name) on the card: \(error.localizedDescription)")
        }
    }

    /// After a print finishes, put the next waiting item on the card while the bed is cleared
    /// (if Settings › Print queue allows it). Waits for the finished file's clean-up first.
    func uploadNextAfterPrintIfWanted() {
        guard PrintQueue.shared.autoUploadNext, !queueWaiting.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.canPrintFromQueue, let next = self.queueWaiting.first else { return }
            self.appendConsoleNote("Putting \(next.name) on the card (the last print finished)")
            self.uploadNextWaiting()
        }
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
        // App Store build: the sandbox needs the user's OK for this card (asked once).
        let access = try CardAccess.open(volume)
        defer { access?.stopAccessingSecurityScopedResource() }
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
