import Foundation
import AppKit
import Observation
import UniformTypeIdentifiers

/// What the printer says about its firmware in reply to `M115` (safe any time, even mid-print).
///
/// Junction can read the version over USB but never flashes the printer. The Ender 3 V2
/// only installs firmware from a `.bin` file on its SD card at power-on, and the stock
/// firmware's text upload (`M28`) can't carry a binary file intact. So updating is a
/// guided job: download the file, copy it to a card in the Mac's card reader, then
/// power-cycle the printer with the card in it (see `FirmwareUpdater`).
struct FirmwareIdentity: Codable, Equatable {
    /// The whole `FIRMWARE_NAME:…` line, as the printer sent it.
    var raw: String
    /// e.g. "Marlin 2.0.8.2 (Jul  6 2022 19:18:56)".
    var name: String
    var sourceURL: String?
    var machine: String?
    /// When the firmware was compiled, from the date Marlin puts in brackets after the version.
    var buildDate: Date?

    init?(m115Line line: String) {
        guard let start = line.range(of: "FIRMWARE_NAME:") else { return nil }
        let text = String(line[start.lowerBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        raw = text
        let fields = Self.fields(in: text)
        name = fields["FIRMWARE_NAME"] ?? text
        sourceURL = fields["SOURCE_CODE_URL"]
        machine = fields["MACHINE_TYPE"]
        buildDate = Self.compileDate(in: text)
    }

    /// The version without the build date, e.g. "Marlin 2.0.8.2".
    var shortName: String {
        if let paren = name.firstIndex(of: "(") {
            return name[..<paren].trimmingCharacters(in: .whitespaces)
        }
        return name
    }

    /// The community "Professional Firmware" for the Ender 3 V2/S1 (github.com/mriscoc/Ender3V2S1).
    var isProfessionalFirmware: Bool {
        let l = raw.lowercased()
        return l.contains("mriscoc") || l.contains("ender3v2s1") || l.contains("professional")
    }

    /// Creality's own builds point at the main Marlin repository (or Creality's) and
    /// call the machine "Ender-3 V2".
    var isCrealityStock: Bool {
        guard !isProfessionalFirmware else { return false }
        let l = raw.lowercased()
        return l.contains("creality") || (machine ?? "").lowercased().contains("ender-3 v2")
    }

    var kindDescription: String {
        if isProfessionalFirmware { return "Professional Firmware (community)" }
        if isCrealityStock { return "Creality firmware" }
        return "Marlin"
    }

    // MARK: Parsing

    private static let keys = ["FIRMWARE_NAME", "SOURCE_CODE_URL", "PROTOCOL_VERSION",
                               "MACHINE_TYPE", "EXTRUDER_COUNT", "UUID"]

    /// Splits "FIRMWARE_NAME:Marlin 2.0.8.2 (…) SOURCE_CODE_URL:github.com/… MACHINE_TYPE:Ender-3 V2"
    /// into its fields. Values can contain spaces, so each runs up to the next known key.
    static func fields(in text: String) -> [String: String] {
        var found: [(key: String, range: Range<String.Index>)] = []
        for key in keys {
            if let r = text.range(of: key + ":") { found.append((key, r)) }
        }
        found.sort { $0.range.lowerBound < $1.range.lowerBound }
        var result: [String: String] = [:]
        for (i, item) in found.enumerated() {
            let end = i + 1 < found.count ? found[i + 1].range.lowerBound : text.endIndex
            result[item.key] = text[item.range.upperBound..<end].trimmingCharacters(in: .whitespaces)
        }
        return result
    }

    /// Marlin prints `__DATE__`, e.g. "(Jul  6 2022 19:18:56)". Some builds instead carry
    /// a release date such as "20260106"; that's used when there's no bracketed date.
    static func compileDate(in text: String) -> Date? {
        let posix = Locale(identifier: "en_US_POSIX")
        if let match = text.range(of: #"(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) +\d{1,2} \d{4}"#,
                                  options: .regularExpression) {
            let parts = text[match].split(separator: " ", omittingEmptySubsequences: true)
            if parts.count == 3 {
                let f = DateFormatter()
                f.locale = posix
                f.timeZone = TimeZone(identifier: "UTC")
                f.dateFormat = "MMM d yyyy"
                if let d = f.date(from: parts.joined(separator: " ")) { return d }
            }
        }
        if let match = text.range(of: #"(?<!\d)20\d{6}(?!\d)"#, options: .regularExpression) {
            return FirmwareRelease.dateFromTag(String(text[match]))
        }
        return nil
    }
}

/// The main board inside the Ender 3 V2. Firmware is built for one or the other, and the
/// printer can't tell Junction which it has.
enum MainBoard: String, CaseIterable, Identifiable, Codable {
    case v422 = "4.2.2"
    case v427 = "4.2.7"

    var id: String { rawValue }
    /// How firmware file names refer to the board.
    var token: String { rawValue.replacingOccurrences(of: ".", with: "") }
}

struct FirmwareAsset: Equatable {
    var name: String
    var url: URL
    var size: Int64
}

struct FirmwareRelease: Equatable {
    var tag: String
    var title: String
    var date: Date?
    var page: URL
    var assets: [FirmwareAsset]

    /// "20260106" → 6 January 2026 (UTC).
    static func dateFromTag(_ tag: String) -> Date? {
        guard tag.count == 8, tag.allSatisfy(\.isNumber) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd"
        return f.date(from: tag)
    }

    /// The file for this printer. Professional Firmware names its files like
    /// "Ender3V2-422-BLTUBL-20260106.bin": board 422/427, then MM (manual mesh, no probe)
    /// or BLT (BLTouch/CR Touch), with UBL when it uses Unified Bed Leveling.
    /// Bilinear leveling (no UBL) is preferred because Junction's start G-code runs `G29`.
    static func pick(_ names: [String], board: MainBoard, probe: Bool) -> String? {
        let candidates = names.filter { name in
            let l = name.lowercased()
            let ext = (l as NSString).pathExtension
            guard ext == "bin" || ext == "zip" else { return false }
            guard l.contains("ender3v2") || l.contains("e3v2") else { return false }
            guard l.contains("-\(board.token)-") || l.contains("_\(board.token)_") || l.contains("v\(board.token)") else { return false }
            let hasProbe = l.contains("blt") || l.contains("crt") || l.contains("bltouch")
            return probe ? hasProbe : (!hasProbe && (l.contains("-mm-") || l.contains("_mm_") || l.contains("manual")))
        }
        func score(_ name: String) -> Int {
            let l = name.lowercased()
            var s = 0
            if l.hasSuffix(".bin") { s += 2 }
            if !l.contains("ubl") { s += 4 }
            if l.contains("mpc") { s -= 1 } // model predictive temperature control: fine, but less familiar
            return s
        }
        return candidates.max { score($0) < score($1) }
    }
}

/// Finds, downloads and prepares firmware for the Ender 3 V2, and walks through flashing it.
@MainActor
@Observable
final class FirmwareUpdater {
    static let shared = FirmwareUpdater()

    /// The community Professional Firmware, the only Ender 3 V2 firmware published with a
    /// machine-readable release feed. Creality posts its builds on a web page instead.
    static let professionalRepo = "mriscoc/Ender3V2S1"
    static let professionalPage = URL(string: "https://github.com/mriscoc/Ender3V2S1")!
    static let professionalInstallGuide = URL(string: "https://github.com/mriscoc/Ender3V2S1/wiki/How-to-install-the-firmware")!
    static let professionalWiki = URL(string: "https://github.com/mriscoc/Ender3V2S1/wiki")!
    static let professionalForum = URL(string: "https://github.com/mriscoc/Ender3V2S1/discussions")!
    static let professionalReddit = URL(string: "https://www.reddit.com/r/Ender3v2Firmware")!
    static let professionalReleases = URL(string: "https://github.com/mriscoc/Ender3V2S1/releases")!
    static let crealityPage = URL(string: "https://www.creality.com/pages/download-ender-3-v2")!

    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Junction/Firmware", isDirectory: true)

    private enum Keys {
        static let board = "firmware.board"
        static let probe = "firmware.probe"
        static let autoCheck = "firmware.autoCheck"
        static let lastCheck = "firmware.lastCheck"
        static let lastIdentity = "firmware.lastIdentity"
        static let pendingFlash = "firmware.pendingFlash"
    }

    enum CheckState: Equatable {
        case idle
        case checking
        case failed(String)
    }

    enum DownloadState: Equatable {
        case idle
        case downloading(done: Int64, total: Int64)
        case failed(String)
    }

    /// A card prepared for flashing, remembered until the printer reports what it's running.
    struct PendingFlash: Codable, Equatable {
        var fileName: String
        var firmwareName: String
        var preparedAt: Date
        var previous: FirmwareIdentity?
    }

    /// What happened after the last prepared card, once the printer answered M115 again.
    enum FlashOutcome: Equatable {
        case updated(from: String?, to: String)
        case unchanged(String)
    }

    var board: MainBoard? = UserDefaults.standard.string(forKey: Keys.board).flatMap(MainBoard.init(rawValue:)) {
        didSet { UserDefaults.standard.set(board?.rawValue, forKey: Keys.board) }
    }
    var hasProbe: Bool = UserDefaults.standard.object(forKey: Keys.probe) as? Bool ?? true {
        didSet { UserDefaults.standard.set(hasProbe, forKey: Keys.probe) }
    }
    /// Look for new Professional Firmware at most once a day after connecting.
    var checkAutomatically: Bool = UserDefaults.standard.object(forKey: Keys.autoCheck) as? Bool ?? true {
        didSet { UserDefaults.standard.set(checkAutomatically, forKey: Keys.autoCheck) }
    }

    /// The last firmware the printer reported, kept so the window works while disconnected.
    private(set) var installed: FirmwareIdentity?
    private(set) var latest: FirmwareRelease?
    private(set) var checkState: CheckState = .idle
    private(set) var downloadState: DownloadState = .idle
    /// The firmware file ready to copy to a card: downloaded here or chosen by the user.
    var chosenFile: URL?
    private(set) var pendingFlash: PendingFlash?
    private(set) var outcome: FlashOutcome?

    @ObservationIgnored private var downloadTask: URLSessionDownloadTask?

    private init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: Keys.lastIdentity) {
            installed = try? JSONDecoder().decode(FirmwareIdentity.self, from: data)
        }
        if let data = d.data(forKey: Keys.pendingFlash) {
            pendingFlash = try? JSONDecoder().decode(PendingFlash.self, from: data)
        }
    }

    // MARK: - What the printer runs

    /// Called with every M115 reply. Also settles a pending flash: if the printer now
    /// reports a different firmware, the update worked.
    func printerReported(_ identity: FirmwareIdentity) {
        if let pending = pendingFlash {
            if let previous = pending.previous, previous.raw == identity.raw {
                // Only call it unchanged once the printer has had time to be power-cycled.
                if Date().timeIntervalSince(pending.preparedAt) > 60 {
                    outcome = .unchanged(identity.shortName)
                }
            } else {
                outcome = .updated(from: pending.previous?.shortName, to: identity.shortName)
                setPending(nil)
            }
        }
        installed = identity
        if let data = try? JSONEncoder().encode(identity) {
            UserDefaults.standard.set(data, forKey: Keys.lastIdentity)
        }
        checkIfDue()
    }

    private func setPending(_ value: PendingFlash?) {
        pendingFlash = value
        if let value, let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: Keys.pendingFlash)
        } else {
            UserDefaults.standard.removeObject(forKey: Keys.pendingFlash)
        }
    }

    func clearOutcome() {
        outcome = nil
    }

    func forgetPendingFlash() {
        setPending(nil)
        outcome = nil
    }

    // MARK: - Is there something newer?

    enum Availability: Equatable {
        /// Not checked yet, or the printer hasn't said what it runs.
        case unknown
        case upToDate
        /// The printer runs Professional Firmware and a newer release is out.
        case update(FirmwareRelease)
        /// The printer runs Creality or other firmware; Professional Firmware is an alternative.
        case alternative(FirmwareRelease)
    }

    var availability: Availability {
        guard let latest, let installed else { return .unknown }
        guard installed.isProfessionalFirmware else { return .alternative(latest) }
        guard let built = installed.buildDate, let released = latest.date else { return .unknown }
        // Builds are compiled around the release date; a day either way is the same release.
        return built.addingTimeInterval(36 * 3600) < released ? .update(latest) : .upToDate
    }

    var updateAvailable: Bool {
        if case .update = availability { return true }
        return false
    }

    func checkIfDue() {
        guard checkAutomatically, checkState != .checking else { return }
        let last = UserDefaults.standard.object(forKey: Keys.lastCheck) as? Date ?? .distantPast
        guard latest == nil || Date().timeIntervalSince(last) > 24 * 3600 else { return }
        check()
    }

    func check() {
        guard checkState != .checking else { return }
        checkState = .checking
        Task {
            do {
                latest = try await Self.fetchLatestProfessional()
                checkState = .idle
                UserDefaults.standard.set(Date(), forKey: Keys.lastCheck)
            } catch {
                checkState = .failed(error.localizedDescription)
            }
        }
    }

    static func fetchLatestProfessional() async throws -> FirmwareRelease {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(professionalRepo)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Junction", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw FirmwareError("Couldn't reach GitHub to look for new firmware.")
        }
        let tag = json["tag_name"] as? String ?? ""
        let published = (json["published_at"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
        let assets: [FirmwareAsset] = (json["assets"] as? [[String: Any]] ?? []).compactMap { a in
            guard let name = a["name"] as? String,
                  let link = a["browser_download_url"] as? String, let url = URL(string: link) else { return nil }
            return FirmwareAsset(name: name, url: url, size: (a["size"] as? NSNumber)?.int64Value ?? 0)
        }
        let page = (json["html_url"] as? String).flatMap(URL.init(string:)) ?? professionalPage
        return FirmwareRelease(tag: tag, title: json["name"] as? String ?? tag,
                               date: FirmwareRelease.dateFromTag(tag) ?? published,
                               page: page, assets: assets)
    }

    /// The release file that fits this printer, if the release has one.
    var matchingAsset: FirmwareAsset? {
        guard let latest, let board else { return nil }
        guard let name = FirmwareRelease.pick(latest.assets.map(\.name), board: board, probe: hasProbe) else { return nil }
        return latest.assets.first { $0.name == name }
    }

    // MARK: - Downloading

    var isDownloading: Bool {
        if case .downloading = downloadState { return true }
        return false
    }

    func download(_ asset: FirmwareAsset) {
        guard !isDownloading, let latest, let board else { return }
        downloadState = .downloading(done: 0, total: asset.size)
        let dir = Self.folder.appendingPathComponent(latest.tag.isEmpty ? "latest" : latest.tag, isDirectory: true)
        let probe = hasProbe
        Task {
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let file = try await fetch(asset, into: dir)
                chosenFile = try await Self.firmwareBin(from: file, board: board, probe: probe)
                downloadState = .idle
            } catch let error as URLError where error.code == .cancelled {
                downloadState = .idle
            } catch {
                downloadState = .failed(error.localizedDescription)
            }
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
        downloadState = .idle
    }

    private func fetch(_ asset: FirmwareAsset, into dir: URL) async throws -> URL {
        let dest = dir.appendingPathComponent(asset.name)
        try? FileManager.default.removeItem(at: dest)
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
            let task = URLSession.shared.downloadTask(with: asset.url) { temp, response, error in
                if let error { cont.resume(throwing: error); return }
                guard let temp, (response as? HTTPURLResponse)?.statusCode == 200 else {
                    cont.resume(throwing: FirmwareError("The download failed."))
                    return
                }
                do {
                    try FileManager.default.moveItem(at: temp, to: dest)
                    cont.resume(returning: dest)
                } catch {
                    cont.resume(throwing: error)
                }
            }
            downloadTask = task
            task.resume()
            Task { @MainActor [weak self] in
                while let self, task.state == .running {
                    let expected = task.countOfBytesExpectedToReceive > 0 ? task.countOfBytesExpectedToReceive : asset.size
                    self.downloadState = .downloading(done: task.countOfBytesReceived, total: expected)
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        }
    }

    /// A `.bin` as is, or the right `.bin` from inside a `.zip`.
    static func firmwareBin(from file: URL, board: MainBoard?, probe: Bool) async throws -> URL {
        let ext = file.pathExtension.lowercased()
        if ext == "bin" { return file }
        guard ext == "zip" else { throw FirmwareError("Firmware must be a .bin file (or a .zip with one inside).") }
        let fm = FileManager.default
        let out = file.deletingPathExtension()
        try? fm.removeItem(at: out)
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let unzip = await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-x", "-k", file.path, out.path], timeout: 120)
        guard unzip.status == 0 else { throw FirmwareError("The .zip couldn't be opened.") }
        let bins = binFiles(in: out)
        if bins.count == 1, let only = bins.first { return only }
        if let board, let name = FirmwareRelease.pick(bins.map(\.lastPathComponent), board: board, probe: probe),
           let match = bins.first(where: { $0.lastPathComponent == name }) {
            return match
        }
        if bins.isEmpty { throw FirmwareError("There's no .bin firmware file in that .zip.") }
        throw FirmwareError("That .zip has \(bins.count) firmware files. Open it in Finder and choose the one for your board.")
    }

    private static func binFiles(in folder: URL) -> [URL] {
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return all.filter {
            $0.pathExtension.lowercased() == "bin" && !$0.lastPathComponent.hasPrefix("._") && !$0.path.contains("__MACOSX")
        }
    }

    /// Lets the user pick a file downloaded from Creality (or anywhere else).
    func chooseFile() {
        let panel = NSOpenPanel()
        panel.title = "Choose a firmware file"
        panel.message = "Choose the .bin firmware file (or the .zip it came in) for your Ender 3 V2's board."
        panel.allowedContentTypes = [UTType(filenameExtension: "bin"), UTType.zip].compactMap { $0 }
        panel.allowsMultipleSelection = false
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let board = board
        let probe = hasProbe
        Task {
            do {
                chosenFile = try await Self.firmwareBin(from: url, board: board, probe: probe)
                downloadState = .idle
            } catch {
                downloadState = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: - The SD card

    struct CardInfo {
        var url: URL
        var name: String
        var format: String
        var capacity: Int64?
        var isFAT32: Bool { format.lowercased().contains("fat32") || (format.lowercased().contains("ms-dos") && !format.lowercased().contains("fat16")) }
        var isExFAT: Bool { format.lowercased().contains("exfat") }
    }

    static func cards() -> [CardInfo] {
        PrintQueue.mountedCards().map { url in
            let v = try? url.resourceValues(forKeys: [.volumeLocalizedNameKey, .volumeLocalizedFormatDescriptionKey,
                                                      .volumeTotalCapacityKey])
            return CardInfo(url: url, name: v?.volumeLocalizedName ?? url.lastPathComponent,
                            format: v?.volumeLocalizedFormatDescription ?? "",
                            capacity: v?.volumeTotalCapacity.map(Int64.init))
        }
    }

    struct PreparedCard: Equatable {
        var fileName: String
        var cardName: String
        /// Older .bin files that were on the card and were moved into a folder.
        var movedAside: [String]
        var ejected: Bool
    }

    /// The printer flashes a .bin in the card's top folder at power-on, but only if its name
    /// differs from the last file it flashed, so every copy gets a fresh, short name.
    static func freshFileName(now: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "ddHHmm"
        return "FW\(f.string(from: now)).bin"
    }

    /// Copies the firmware to the card's top folder under a fresh name. Any other .bin in
    /// the top folder is moved into "old-firmware" (the printer only looks at the top
    /// folder), so it can't be flashed by mistake. Nothing is deleted.
    func prepare(card: CardInfo, eject: Bool) throws -> PreparedCard {
        guard let source = chosenFile else { throw FirmwareError("Choose or download a firmware file first.") }
        // The App Store build may only write to a card the user has allowed once.
        let access = try CardAccess.open(card.url)
        defer { access?.stopAccessingSecurityScopedResource() }
        let fm = FileManager.default
        var moved: [String] = []
        let top = (try? fm.contentsOfDirectory(at: card.url, includingPropertiesForKeys: nil)) ?? []
        let oldBins = top.filter { $0.pathExtension.lowercased() == "bin" && !$0.lastPathComponent.hasPrefix("._") }
        if !oldBins.isEmpty {
            let aside = card.url.appendingPathComponent("old-firmware", isDirectory: true)
            try fm.createDirectory(at: aside, withIntermediateDirectories: true)
            for bin in oldBins {
                var dest = aside.appendingPathComponent(bin.lastPathComponent)
                var n = 2
                while fm.fileExists(atPath: dest.path) {
                    dest = aside.appendingPathComponent("\(bin.deletingPathExtension().lastPathComponent)-\(n).bin")
                    n += 1
                }
                try fm.moveItem(at: bin, to: dest)
                moved.append(bin.lastPathComponent)
            }
        }
        var name = Self.freshFileName()
        if fm.fileExists(atPath: card.url.appendingPathComponent(name).path) || moved.contains(name) {
            name = "FW\(Int.random(in: 100000...999999)).bin"
        }
        try fm.copyItem(at: source, to: card.url.appendingPathComponent(name))
        // The Mac leaves "._" metadata files beside copies on FAT cards; one ending in .bin
        // in the top folder could confuse the printer's bootloader.
        try? fm.removeItem(at: card.url.appendingPathComponent("._" + name))
        var ejected = false
        if eject {
            try NSWorkspace.shared.unmountAndEjectDevice(at: card.url)
            ejected = true
        }
        setPending(PendingFlash(fileName: name, firmwareName: source.lastPathComponent,
                                preparedAt: Date(), previous: installed))
        outcome = nil
        return PreparedCard(fileName: name, cardName: card.name, movedAside: moved, ejected: ejected)
    }
}

struct FirmwareError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension PrinterModel {
    /// Asks the printer what firmware it runs. Read-only, safe any time.
    func readFirmwareVersion() {
        guard canControl else { return }
        send("M115")
    }

    /// Picks up the `FIRMWARE_NAME:` line of any M115 reply, whoever asked for it.
    func parseFirmwareLine(_ line: String) {
        guard line.contains("FIRMWARE_NAME:"), let identity = FirmwareIdentity(m115Line: line) else { return }
        FirmwareUpdater.shared.printerReported(identity)
    }
}
