import Foundation
import Observation
import AppKit

/// One print waiting in the queue. Its G-code is copied into Junction's own queue folder,
/// so it doesn't matter if the original moves or is deleted.
struct QueueItem: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    /// File name inside `PrintQueue.filesDir`.
    var fileName: String
    var addedAt: Date
    /// Where it came from: "Claude", "Muse", "Finder" or "Junction".
    var source: String
    var note: String?
    var originalPath: String?
    var bytes: Int
    // Filled in once the file has been read.
    var layers: Int?
    var estimatedSeconds: Double?
    var filamentG: Double?
    var filamentMM: Double?
    // Set after uploading to the printer's SD card, so Junction can follow that print.
    var sdName: String?
    var sdBytes: Int?
    var lastPrintedAt: Date?
}

/// The print queue: an ordered list stored in
/// `~/Library/Application Support/Junction/Queue/queue.json`, with the files next to it.
///
/// Claude adds files through `junction-mcp`, which drops them in `Queue/Inbox/`
/// (`<id>.gcode`, then `<id>.json` with name, note and source; `<id>.remove` holds an
/// item id to remove). Junction is the only writer of `queue.json`. Keep this in step with
/// `Sources/JunctionMCP/main.swift`.
@MainActor
@Observable
final class PrintQueue {
    static let shared = PrintQueue()

    /// The queue folder, shared with junction-mcp: Application Support/Junction/Queue, or
    /// in the App Store build the App Group folder both are signed for.
    static let queueDir = Distribution.sharedFolder?.appendingPathComponent("Queue", isDirectory: true)
        ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Junction/Queue", isDirectory: true)
    static let inboxDir = queueDir.appendingPathComponent("Inbox", isDirectory: true)
    static let filesDir = queueDir.appendingPathComponent("Files", isDirectory: true)
    static let queueFile = queueDir.appendingPathComponent("queue.json")
    static let gcodeExtensions: Set<String> = ["gcode", "gco", "g"]

    private(set) var items: [QueueItem] = []
    var selection: QueueItem.ID?
    /// Items whose file is being read for layers, time and the preview.
    private(set) var analyzing: Set<UUID> = []
    var lastError: String?
    /// "Upload all to card" is working through the waiting items one by one.
    var uploadingAll = false
    /// After a print finishes, put the next waiting item on the card (Settings › Print queue).
    var autoUploadNext: Bool = UserDefaults.standard.object(forKey: "autoUploadNext") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoUploadNext, forKey: "autoUploadNext") }
    }

    /// The parsed file for the selected item, for the 3D preview.
    private(set) var preview: (id: UUID, file: GCodeFile)?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var inboxTimer: Timer?
    /// File sizes seen in the inbox folder on the last check, to wait for syncing to finish.
    @ObservationIgnored private var inboxFolderSizes: [String: Int] = [:]

    // MARK: Inbox folder settings

    static let inboxFolderKey = "queue.inboxFolder"
    static let addedSubfolder = "Added to Junction"

    /// A folder where an AI agent that doesn't use junction-mcp (like the Muse app for Mac,
    /// or a cloud agent through a synced Dropbox folder) saves G-code. New files join the queue.
    var inboxFolder: URL? = FolderAccess.restore(key: PrintQueue.inboxFolderKey) {
        didSet {
            FolderAccess.save(inboxFolder, key: Self.inboxFolderKey)
            inboxFolderSizes = [:]
        }
    }
    /// Shown as "From …" on files picked up from the inbox folder.
    var inboxFolderSource: String = UserDefaults.standard.string(forKey: "queue.inboxFolderSource") ?? "Muse" {
        didSet { UserDefaults.standard.set(inboxFolderSource, forKey: "queue.inboxFolderSource") }
    }

    private init() {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.inboxDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: Self.filesDir, withIntermediateDirectories: true)
        load()
        processInbox()
        // The MCP server can run while Junction is closed, so check the inbox regularly.
        inboxTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            Task { @MainActor in
                PrintQueue.shared.processInbox()
                PrintQueue.shared.processInboxFolder()
            }
        }
        for item in items where item.layers == nil { analyze(item.id) }
    }

    func url(of item: QueueItem) -> URL { Self.filesDir.appendingPathComponent(item.fileName) }

    func item(_ id: UUID?) -> QueueItem? { items.first { $0.id == id } }

    // MARK: - Changing the queue

    /// Copies a G-code file into the queue.
    @discardableResult
    func add(_ url: URL, name: String? = nil, note: String? = nil, source: String = "Finder") -> QueueItem? {
        guard Self.gcodeExtensions.contains(url.pathExtension.lowercased()) else {
            lastError = "\(url.lastPathComponent) isn't a .gcode file."
            return nil
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let id = UUID()
        let dest = Self.filesDir.appendingPathComponent("\(id.uuidString).gcode")
        do {
            try FileManager.default.copyItem(at: url, to: dest)
        } catch {
            lastError = error.localizedDescription
            return nil
        }
        return insert(id: id, fileURL: dest, name: name ?? url.deletingPathExtension().lastPathComponent,
                      note: note, source: source, originalPath: url.path, addedAt: Date())
    }

    @discardableResult
    private func insert(id: UUID, fileURL: URL, name: String, note: String?, source: String,
                        originalPath: String?, addedAt: Date) -> QueueItem {
        let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let item = QueueItem(id: id, name: name, fileName: fileURL.lastPathComponent, addedAt: addedAt,
                             source: source, note: note, originalPath: originalPath, bytes: size)
        items.append(item)
        lastError = nil
        save()
        analyze(id)
        if selection == nil { selection = id }
        return item
    }

    func remove(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items.remove(at: i)
        try? FileManager.default.removeItem(at: url(of: item))
        if selection == id { selection = items.indices.contains(i) ? items[i].id : items.last?.id }
        if preview?.id == id { preview = nil }
        save()
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        items.move(fromOffsets: source, toOffset: destination)
        save()
    }

    /// Reorders within one group of the queue (e.g. "Ready on the card"), leaving the other
    /// items where they are: the group's slots in the full list are refilled in the new order.
    func move(within group: [UUID], fromOffsets source: IndexSet, toOffset destination: Int) {
        var reordered = group
        reordered.move(fromOffsets: source, toOffset: destination)
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let members = Set(group)
        var next = reordered.makeIterator()
        items = items.map { members.contains($0.id) ? (next.next().flatMap { byID[$0] } ?? $0) : $0 }
        save()
    }

    enum Nudge { case top, up, down, bottom }

    /// Moves one item within its group (Move to Top / Up / Down / to Bottom).
    func nudge(_ id: UUID, _ how: Nudge, within group: [UUID]) {
        guard let i = group.firstIndex(of: id), group.count > 1 else { return }
        let dest: Int
        switch how {
        case .top: dest = 0
        case .up: dest = max(i - 1, 0)
        case .down: dest = min(i + 2, group.count)
        case .bottom: dest = group.count
        }
        move(within: group, fromOffsets: IndexSet(integer: i), toOffset: dest)
    }

    func rename(_ id: UUID, to name: String) {
        guard let i = items.firstIndex(where: { $0.id == id }), !name.isEmpty else { return }
        items[i].name = name
        save()
    }

    func update(_ id: UUID, _ change: (inout QueueItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
        save()
    }

    // MARK: - Claude's inbox

    func processInbox() {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: Self.inboxDir, includingPropertiesForKeys: [.creationDateKey]) else { return }
        let sorted = entries.sorted {
            let a = (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return a < b
        }
        for url in sorted {
            switch url.pathExtension {
            case "json":
                let gcode = url.deletingPathExtension().appendingPathExtension("gcode")
                defer { try? fm.removeItem(at: url) }
                guard fm.fileExists(atPath: gcode.path),
                      let data = try? Data(contentsOf: url),
                      let meta = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) ?? UUID()
                let dest = Self.filesDir.appendingPathComponent("\(id.uuidString).gcode")
                do { try fm.moveItem(at: gcode, to: dest) } catch { continue }
                let added = (meta["addedAt"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) } ?? Date()
                insert(id: id, fileURL: dest, name: meta["name"] as? String ?? "Untitled",
                       note: meta["note"] as? String, source: meta["source"] as? String ?? "Claude",
                       originalPath: meta["originalPath"] as? String, addedAt: added)
            case "remove":
                defer { try? fm.removeItem(at: url) }
                if let text = try? String(contentsOf: url, encoding: .utf8),
                   let id = UUID(uuidString: text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    remove(id)
                }
            default:
                // A .gcode whose .json hasn't arrived yet; leave it. Clear out stragglers after a day.
                if let created = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate,
                   Date().timeIntervalSince(created) > 86_400 {
                    try? fm.removeItem(at: url)
                }
            }
        }
    }

    // MARK: - Inbox folder

    /// Adds G-code that has appeared in the inbox folder, once its size has stopped changing
    /// (so a file still syncing isn't read half-written), then moves the original into
    /// "Added to Junction" inside that folder so it isn't added twice.
    func processInboxFolder() {
        guard let folder = inboxFolder else { return }
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                                                        options: [.skipsHiddenFiles]) else { return }
        var seen: [String: Int] = [:]
        for url in entries where Self.gcodeExtensions.contains(url.pathExtension.lowercased()) {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            let size = values.fileSize ?? 0
            guard size > 0, inboxFolderSizes[url.path] == size else {
                seen[url.path] = size
                continue
            }
            let source = inboxFolderSource.trimmingCharacters(in: .whitespaces)
            guard add(url, source: source.isEmpty ? "Inbox folder" : source) != nil else { continue }
            let added = folder.appendingPathComponent(Self.addedSubfolder, isDirectory: true)
            try? fm.createDirectory(at: added, withIntermediateDirectories: true)
            var dest = added.appendingPathComponent(url.lastPathComponent)
            if fm.fileExists(atPath: dest.path) {
                let stamp = Int(Date().timeIntervalSince1970)
                dest = added.appendingPathComponent("\(url.deletingPathExtension().lastPathComponent) \(stamp).\(url.pathExtension)")
            }
            if (try? fm.moveItem(at: url, to: dest)) == nil {
                // Couldn't move it: delete the original rather than add it again next time.
                try? fm.removeItem(at: url)
            }
        }
        inboxFolderSizes = seen
    }

    // MARK: - Reading files

    /// Reads the file in the background for layers, time and filament.
    private func analyze(_ id: UUID) {
        guard let item = item(id), !analyzing.contains(id) else { return }
        analyzing.insert(id)
        let url = url(of: item)
        Task.detached(priority: .utility) {
            let file = try? GCodeFile.load(url: url)
            await MainActor.run {
                let queue = PrintQueue.shared
                queue.analyzing.remove(id)
                guard let file else { return }
                queue.update(id) {
                    $0.layers = file.layerCount
                    $0.estimatedSeconds = file.estimatedTotalSeconds
                    $0.filamentG = file.totalFilamentG
                    $0.filamentMM = file.totalFilamentMM
                    $0.bytes = file.totalBytes
                }
                if queue.selection == id && queue.preview == nil { queue.preview = (id, file) }
            }
        }
    }

    /// Loads the selected item's toolpath for the 3D preview.
    func loadPreview(for id: UUID?) {
        guard let id, let item = item(id) else { preview = nil; return }
        guard preview?.id != id else { return }
        previewTask?.cancel()
        let url = url(of: item)
        previewTask = Task.detached(priority: .userInitiated) {
            let file = try? GCodeFile.load(url: url)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                let queue = PrintQueue.shared
                if queue.selection == id, let file { queue.preview = (id, file) }
            }
        }
    }

    /// The queue item that was uploaded to the SD card as a file of this size.
    func itemUploaded(sdBytes: Int) -> QueueItem? {
        items.last { $0.sdBytes == sdBytes }
    }

    /// The queue item Junction uploaded whose expected card size is within 2% of `sdBytes`
    /// (the closest one), for when the card's copy isn't exactly the size worked out.
    func itemUploaded(near sdBytes: Int) -> QueueItem? {
        items.filter { $0.sdBytes.map { SDByteMap.isClose($0, sdBytes, tolerance: 0.02) } ?? false }
            .min { abs(($0.sdBytes ?? 0) - sdBytes) < abs(($1.sdBytes ?? 0) - sdBytes) }
    }

    /// The queue item whose file has exactly this many bytes.
    func item(bytes: Int) -> QueueItem? {
        items.last { $0.bytes == bytes }
    }

    // MARK: - Storage

    private struct Stored: Codable {
        var version = 1
        var items: [QueueItem]
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.queueFile) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let stored = try? decoder.decode(Stored.self, from: data) {
            items = stored.items.filter { FileManager.default.fileExists(atPath: url(of: $0).path) }
            selection = items.first?.id
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(Stored(items: items)).write(to: Self.queueFile, options: .atomic)
        } catch {
            lastError = "Couldn't save the queue: \(error.localizedDescription)"
        }
    }

    func revealInFinder(_ item: QueueItem) {
        NSWorkspace.shared.activateFileViewerSelecting([url(of: item)])
    }
}
