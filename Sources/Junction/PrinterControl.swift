import Foundation

/// Reports shown in a sheet.
enum ReportKind: String {
    case firmware = "Firmware info"
    case settings = "Printer settings"
    case mesh = "Bed mesh"

    var command: String {
        switch self {
        case .firmware: return "M115"
        case .settings: return "M503"
        case .mesh: return "M420 V"
        }
    }
}

/// A file on the printer's SD card, from `M20 L`.
struct SDFile: Identifiable, Hashable {
    let name: String        // 8.3 DOS name, used to select the file
    let size: Int?
    let longName: String?
    /// From the card (`M20 T`, where the firmware supports it) or, for files Junction
    /// uploaded, the time of the upload.
    var date: Date?

    var id: String { name }
    var displayName: String { longName ?? name }

    /// Parses "BENCHY~1.GCO 3512345 3DBenchy_Ender3V2.gcode" or "BENCHY~1.GCO 3512345".
    init?(listLine line: String) {
        let parts = line.split(separator: " ", omittingEmptySubsequences: true)
        guard let first = parts.first else { return nil }
        name = String(first)
        size = parts.count > 1 ? Int(parts[1]) : nil
        var rest = parts.dropFirst(2)
        // Newer Marlin with M20 T puts the FAT timestamp (date << 16 | time) here as 0x….
        if let t = rest.first, t.hasPrefix("0x"), let v = UInt32(t.dropFirst(2), radix: 16) {
            date = SDFile.fatDate(v)
            rest = rest.dropFirst()
        }
        longName = rest.isEmpty ? nil : rest.joined(separator: " ")
    }

    static func fatDate(_ v: UInt32) -> Date? {
        let d = v >> 16, t = v & 0xFFFF
        var c = DateComponents()
        c.year = Int(d >> 9) + 1980
        c.month = Int((d >> 5) & 0x0F)
        c.day = Int(d & 0x1F)
        c.hour = Int(t >> 11)
        c.minute = Int((t >> 5) & 0x3F)
        c.second = Int(t & 0x1F) * 2
        guard (1...12).contains(c.month ?? 0), (1...31).contains(c.day ?? 0), c.year! > 1980 else { return nil }
        return Calendar.current.date(from: c)
    }

    // MARK: Upload dates Junction remembers

    private static let uploadDatesKey = "sdUploadDates"

    static func rememberUpload(_ name: String, at date: Date = Date()) {
        var all = UserDefaults.standard.dictionary(forKey: uploadDatesKey) as? [String: Double] ?? [:]
        all[name.uppercased()] = date.timeIntervalSince1970
        UserDefaults.standard.set(all, forKey: uploadDatesKey)
    }

    static func forgetUpload(_ name: String) {
        var all = UserDefaults.standard.dictionary(forKey: uploadDatesKey) as? [String: Double] ?? [:]
        all[name.uppercased()] = nil
        UserDefaults.standard.set(all, forKey: uploadDatesKey)
    }

    static func rememberedUploadDate(_ name: String) -> Date? {
        let all = UserDefaults.standard.dictionary(forKey: uploadDatesKey) as? [String: Double] ?? [:]
        return all[name.uppercased()].map { Date(timeIntervalSince1970: $0) }
    }

    /// Files the Mac or Windows left on the card (.Trashes, ._ resource forks, Spotlight,
    /// System Volume Information…), which the list hides.
    var isSystemFile: Bool {
        let hiddenDirs: Set<String> = ["TRASHE~1", "SPOTLI~1", "FSEVEN~1", "SYSTEM~1", "TEMPOR~1", "DOCUME~1"]
        let shortParts = name.uppercased().split(separator: "/").map(String.init)
        if shortParts.dropLast().contains(where: { hiddenDirs.contains($0) }) { return true }
        if let first = shortParts.last?.first, first == "_" { return true }
        if let long = longName {
            let leaf = long.split(separator: "/").last.map(String.init) ?? long
            if leaf.hasPrefix(".") { return true }
        }
        return false
    }
}

/// Printer control: every command here is sent only when Sagar presses a button in the
/// Control window. Motion, homing, extrusion and leveling are refused while a job is on
/// the SD card (printing or paused); live tuning, temperatures and pause/resume/stop are not.
extension PrinterModel {
    /// Commands Junction already uses for monitoring; they never change anything.
    static let readOnlyCommands: Set<String> = ["M105", "M27", "M155", "M115", "M503", "M114", "M20", "M420 V", "M119"]

    var canControl: Bool { connection == .connected }

    /// A print is on the SD card and not finished: printing or paused.
    var jobActive: Bool {
        if isPrinting { return true }
        guard let byte = sdByte, let total = sdTotal, !finished else { return false }
        return byte > 0 && byte < total
    }

    var isPaused: Bool { jobActive && !isPrinting }

    /// Motion is allowed only when connected and no job is active.
    var canMove: Bool { canControl && !jobActive && hostJob?.isActive != true }

    // MARK: Motion

    func home(_ axes: [String] = []) {
        guard canMove else { return }
        send(axes.isEmpty ? "G28" : "G28 " + axes.joined(separator: " "))
        homedAxes.formUnion(axes.isEmpty ? ["X", "Y", "Z"] : axes)
        send("M114")
    }

    func jog(_ axis: String, by distance: Double) {
        guard canMove, homedAxes.contains(axis) else { return }
        let feed = axis == "Z" ? 600 : 3000
        send("G91")
        send("G0 \(axis)\(format(distance)) F\(feed)")
        send("G90")
        send("M114")
    }

    func moveToCenter() {
        guard canMove, homedAxes.isSuperset(of: ["X", "Y", "Z"]) else { return }
        // Lift first so the nozzle never drags across the bed.
        send("G91")
        send("G0 Z5 F600")
        send("G90")
        send("G0 X110 Y110 F3000")
        send("M114")
    }

    func motorsOff() {
        guard canMove else { return }
        send("M84")
        homedAxes = []
    }

    func refreshPosition() {
        guard canControl else { return }
        send("M114")
    }

    // MARK: Temperature and fan

    func setNozzle(_ celsius: Int) {
        guard canControl else { return }
        send("M104 S\(min(max(celsius, 0), 260))")
    }

    func setBed(_ celsius: Int) {
        guard canControl else { return }
        send("M140 S\(min(max(celsius, 0), 100))")
    }

    func preheat(nozzle: Int, bed: Int) {
        setNozzle(nozzle)
        setBed(bed)
    }

    func coolDown() {
        setNozzle(0)
        setBed(0)
    }

    func setFan(percent: Double) {
        guard canControl else { return }
        let p = min(max(percent, 0), 100)
        send(p < 0.5 ? "M107" : "M106 S\(Int((p / 100 * 255).rounded()))")
    }

    // MARK: Extruder

    /// Marlin refuses cold extrusion below 170 °C; we ask for 180 °C to be safe.
    var nozzleHotEnough: Bool { (nozzleTemp ?? 0) >= 180 }

    func extrude(_ mm: Double) {
        guard canMove, nozzleHotEnough else { return }
        send("M83")
        send("G1 E\(format(mm)) F180")
        send("M82")
    }

    /// Filament change (M600): parks, unloads and waits for the new filament on the
    /// printer's screen. Works mid-print if the firmware has it enabled.
    func filamentChange() {
        guard canControl else { return }
        send("M600")
    }

    // MARK: Live tuning (safe during a print)

    func setSpeed(percent: Int) {
        guard canControl else { return }
        send("M220 S\(min(max(percent, 10), 300))")
    }

    func setFlow(percent: Int) {
        guard canControl else { return }
        send("M221 S\(min(max(percent, 50), 150))")
    }

    func babystep(_ z: Double) {
        guard canControl else { return }
        send("M290 Z\(format(z))")
        babystepTotal += z
    }

    // MARK: SD card printing

    func listSDFiles() {
        guard canControl else { return }
        // T asks for timestamps; firmware without that feature ignores it.
        send("M20 L T")
    }

    func mountSDCard() {
        guard canMove else { return }
        send("M21")
    }

    /// Files can be deleted when connected and nothing is printing or uploading.
    var canManageSDFiles: Bool {
        connection == .connected && !jobActive && hostJob?.isActive != true && sdDeletion?.isRunning != true
    }

    /// Deletes files from the printer's SD card (M30, one per file), then refreshes the list.
    /// Only when Sagar presses Delete and confirms; refused during a print or upload.
    /// Files go one at a time, each waiting for Marlin's "File deleted" / "Deletion failed"
    /// (or 6 s), so `sdDeletion` can show "Deleting 3 of 12…". Afterwards the card is listed
    /// again and anything still on it is reported.
    func deleteSDFiles(_ files: [SDFile]) {
        guard canManageSDFiles, !files.isEmpty else { return }
        sdDeletion = SDDeletion(files: files.map { ($0.name, $0.displayName) })
        deleteNextSDFile()
    }

    func deleteNextSDFile() {
        guard var d = sdDeletion, d.phase == .deleting else { return }
        guard connection == .connected else {
            d.phase = .done
            d.interrupted = true
            sdDeletion = d
            return
        }
        guard d.index < d.files.count else {
            d.phase = .checking
            sdDeletion = d
            listSDFiles()
            // If the list never comes back, finish anyway.
            let id = d.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self, var d = self.sdDeletion, d.id == id, d.phase == .checking else { return }
                d.phase = .done
                d.unchecked = true
                self.sdDeletion = d
            }
            return
        }
        let f = d.files[d.index]
        appendConsoleNote("Deleting \(f.display) from the SD card (\(d.index + 1) of \(d.files.count))")
        send("M30 \(f.name)")
        SDFile.forgetUpload(f.name)
        let id = d.id, index = d.index
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, let d = self.sdDeletion, d.id == id, d.phase == .deleting, d.index == index else { return }
            self.sdDeletionAnswered(failed: false)
        }
    }

    /// Marlin answered the current M30 (or it timed out): move on to the next file.
    func sdDeletionAnswered(failed: Bool) {
        guard var d = sdDeletion, d.phase == .deleting, d.index < d.files.count else { return }
        if failed { d.refused.append(d.files[d.index].display) }
        d.index += 1
        sdDeletion = d
        deleteNextSDFile()
    }

    /// Called when a fresh card list arrives: finishes a deletion by checking what's left.
    func sdDeletionListed() {
        guard var d = sdDeletion, d.phase == .checking else { return }
        let left = Set(sdFiles.map { $0.name.uppercased() })
        d.stillThere = d.files.filter { left.contains($0.name.uppercased()) }.map(\.display)
        d.phase = .done
        sdDeletion = d
        appendConsoleNote(d.summary)
        if d.stillThere.isEmpty && !d.interrupted {
            let id = d.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                if self?.sdDeletion?.id == id { self?.sdDeletion = nil }
            }
        }
    }

    func startPrint(_ file: SDFile) {
        guard canMove else { return }
        clearJobState()
        currentQueueItemID = nil
        junctionSDJob = file.size.map { (file.name, $0) }
        send("M23 \(file.name)")
        send("M24")
    }

    /// After a print Junction started finishes on its own (not stopped, not failed), delete
    /// the file from the SD card with M30, if Settings › Printer allows it (on by default).
    /// Only when the finished job's size matches the file Junction started, so a print
    /// started from the printer's own screen is never deleted.
    func deleteFinishedSDFileIfWanted() {
        guard let job = junctionSDJob else { return }
        junctionSDJob = nil
        let enabled = UserDefaults.standard.object(forKey: "deleteSDAfterPrint") as? Bool ?? true
        guard enabled, let total = sdTotal, total == job.bytes || SDByteMap.isClose(total, job.bytes, tolerance: 0.02) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.canControl, self.hostJob?.isActive != true, !self.jobActive else { return }
            self.appendConsoleNote("Deleting \(job.name) from the SD card (it finished printing)")
            self.send("M30 \(job.name)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.listSDFiles() }
        }
    }

    func pausePrint() {
        if isStreaming { pauseQueueStream(); return }
        guard canControl, isPrinting else { return }
        send("M25")
    }

    func resumePrint() {
        if hostJob?.phase == .paused { resumeQueueStream(); return }
        guard canControl, isPaused else { return }
        send("M24")
    }

    /// Aborts the SD print (M524). Heaters stay as they are; cool down separately.
    func stopPrint() {
        if hostJob?.isActive == true { cancelQueueJob(); return }
        guard canControl, jobActive else { return }
        send("M524")
        junctionSDJob = nil
        recordHistory(.stopped)
        clearJobState()
    }

    // MARK: Leveling and settings

    func autoLevel() {
        guard canMove else { return }
        send("G28")
        send("G29")
        homedAxes = ["X", "Y", "Z"]
        send("M420 S1")
        send("M114")
    }

    func showMesh() {
        requestReport(.mesh)
    }

    /// Writes current settings (including the bed mesh) to the printer's EEPROM.
    func saveSettings() {
        guard canMove else { return }
        send("M500")
    }

    func firmwareInfo() {
        requestReport(.firmware)
    }

    func reportSettings() {
        requestReport(.settings)
    }

    func requestReport(_ kind: ReportKind) {
        guard canControl else { return }
        reportKind = kind
        reportLines = []
        reportComplete = false
        collectingReport = true
        send(kind.command)
        // Don't wait forever if the firmware doesn't answer.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, self.collectingReport, self.reportKind == kind else { return }
            self.collectingReport = false
            self.reportComplete = true
        }
    }

    /// Routine traffic from Junction's polling: temperature and SD progress reports, the
    /// polls themselves, and bare "ok" acknowledgements.
    static func isStatusLine(_ line: String) -> Bool {
        let l = line.trimmingCharacters(in: .whitespaces)
        return l == "ok"
            || l.hasPrefix("T:") || l.hasPrefix("ok T:")
            || l.hasPrefix("SD printing byte") || l.hasPrefix("Not SD printing")
            || l == "→ M105" || l == "→ M27" || l == "→ M155 S2" || l == "→ M27 S3"
    }

    // MARK: Custom

    static func isReadOnly(_ command: String) -> Bool {
        let c = command.trimmingCharacters(in: .whitespaces).uppercased()
        return readOnlyCommands.contains { c == $0 || c.hasPrefix($0 + " ") }
    }

    func sendCustom(_ command: String) {
        let c = command.trimmingCharacters(in: .whitespaces)
        guard canControl, !c.isEmpty else { return }
        send(c)
    }

    private func format(_ d: Double) -> String {
        var s = String(format: "%.3f", d)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }
}


/// Progress of deleting files from the printer's SD card.
struct SDDeletion {
    enum Phase { case deleting, checking, done }
    let id = UUID()
    let files: [(name: String, display: String)]
    var index = 0
    var phase = Phase.deleting
    var refused: [String] = []
    var stillThere: [String] = []
    var interrupted = false
    var unchecked = false

    var isRunning: Bool { phase != .done }
    var failed: Bool { !stillThere.isEmpty || interrupted }

    var summary: String {
        let total = files.count
        switch phase {
        case .deleting: return "Deleting \(min(index + 1, total)) of \(total)…"
        case .checking: return "Checking the card…"
        case .done:
            if interrupted { return "Stopped after \(index) of \(total): the printer disconnected." }
            if unchecked { return "Sent \(total) deletes, but the card didn't list its files to confirm. Press Check card." }
            if stillThere.isEmpty { return total == 1 ? "Deleted \(files[0].display) from the card." : "Deleted all \(total) files from the card." }
            let shown = stillThere.prefix(3).joined(separator: ", ") + (stillThere.count > 3 ? " and \(stillThere.count - 3) more" : "")
            return "Deleted \(total - stillThere.count) of \(total). Still on the card: \(shown)."
        }
    }
}
