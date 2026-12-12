import Foundation
import Observation
import AppKit

/// One print that ran on the printer: kept in
/// `~/Library/Application Support/Junction/History/history.json`.
struct PrintRecord: Codable, Identifiable, Equatable {
    enum Outcome: String, Codable {
        case finished, stopped, failed

        var title: String {
            switch self {
            case .finished: return "Finished"
            case .stopped: return "Stopped"
            case .failed: return "Failed"
            }
        }
        var systemImage: String {
            switch self {
            case .finished: return "checkmark.circle.fill"
            case .stopped: return "stop.circle.fill"
            case .failed: return "exclamationmark.triangle.fill"
            }
        }
    }

    var id: UUID
    var name: String
    var startedAt: Date
    var endedAt: Date
    /// Whether Junction watched it from the start; if not, `startedAt` is estimated.
    var startMeasured: Bool
    var outcome: Outcome
    /// "SD card" or "USB".
    var method: String
    /// Progress reached, 0–1.
    var progress: Double
    var layersDone: Int?
    var layers: Int?
    var estimatedSeconds: Double?
    var filamentG: Double?
    var filamentMM: Double?
    /// The G-code, where Junction last saw it (watch folder, done folder or the queue).
    var gcodePath: String?
    var note: String?

    var seconds: Double { endedAt.timeIntervalSince(startedAt) }
}

@MainActor
@Observable
final class PrintHistory {
    static let shared = PrintHistory()

    static let historyDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Junction/History", isDirectory: true)
    static let historyFile = historyDir.appendingPathComponent("history.json")
    /// Where finished queue prints move their G-code unless Settings picks another folder.
    static let defaultDoneDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Junction/Done", isDirectory: true)

    /// Newest first.
    private(set) var records: [PrintRecord] = []
    var selection: PrintRecord.ID?

    private init() {
        try? FileManager.default.createDirectory(at: Self.historyDir, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: Self.historyFile) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            records = (try? decoder.decode([PrintRecord].self, from: data)) ?? []
        }
        recoverCheckpoint()
    }

    // MARK: - USB print checkpoint

    /// Where a running USB print last got to. Removed when the print ends normally, so if it's
    /// still here at launch, Junction quit or crashed mid-print.
    static let checkpointFile = historyDir.appendingPathComponent("usb-print-in-progress.json")

    static func saveCheckpoint(_ record: PrintRecord) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(record) else { return }
        try? data.write(to: checkpointFile, options: .atomic)
    }

    static func clearCheckpoint() {
        try? FileManager.default.removeItem(at: checkpointFile)
    }

    private func recoverCheckpoint() {
        guard let data = try? Data(contentsOf: Self.checkpointFile) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let record = try? decoder.decode(PrintRecord.self, from: data),
           !records.contains(where: { $0.id == record.id }) {
            records.insert(record, at: 0)
            records.sort { $0.endedAt > $1.endedAt }
            save()
        }
        Self.clearCheckpoint()
    }

    func add(_ record: PrintRecord) {
        records.insert(record, at: 0)
        save()
    }

    func remove(_ id: PrintRecord.ID) {
        records.removeAll { $0.id == id }
        if selection == id { selection = nil }
        save()
    }

    func update(_ id: PrintRecord.ID, _ change: (inout PrintRecord) -> Void) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        change(&records[i])
        save()
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(records) else { return }
        try? data.write(to: Self.historyFile, options: .atomic)
    }

    /// The G-code still exists, so the print can go back in the queue.
    func canReprint(_ record: PrintRecord) -> Bool {
        guard let path = record.gcodePath else { return false }
        return FileManager.default.fileExists(atPath: path)
    }

    /// Puts the print back in the Print Queue. It never starts a print by itself.
    @discardableResult
    func reprint(_ record: PrintRecord) -> Bool {
        guard canReprint(record), let path = record.gcodePath else { return false }
        return PrintQueue.shared.add(URL(fileURLWithPath: path), name: record.name,
                                     note: "Printed again from history", source: "History") != nil
    }

    // MARK: Totals

    var finishedCount: Int { records.filter { $0.outcome == .finished }.count }
    var totalHours: Double { records.reduce(0) { $0 + $1.seconds } / 3600 }
    var totalGrams: Double { records.compactMap(\.filamentG).reduce(0, +) }

    // MARK: Done folder

    /// Where finished queue prints go. Settings › Print queue can choose another folder.
    static var doneDir: URL {
        if let path = UserDefaults.standard.string(forKey: "doneFolderPath"), !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return defaultDoneDir
    }

    /// Moves a finished queue item's G-code into the done folder and takes it out of the
    /// queue. Returns the file's new location.
    static func moveToDone(_ item: QueueItem) -> URL? {
        let queue = PrintQueue.shared
        let source = queue.url(of: item)
        let fm = FileManager.default
        let dir = doneDir
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = item.name.replacingOccurrences(of: "/", with: "-")
        var dest = dir.appendingPathComponent(base).appendingPathExtension("gcode")
        var n = 2
        while fm.fileExists(atPath: dest.path) {
            dest = dir.appendingPathComponent("\(base) \(n)").appendingPathExtension("gcode")
            n += 1
        }
        do {
            try fm.copyItem(at: source, to: dest)
        } catch {
            return nil
        }
        queue.remove(item.id)
        return dest
    }
}
