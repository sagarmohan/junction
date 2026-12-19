import Foundation
import AppKit
import Observation

/// A folder Junction watches. Any app that can save a file (a slicer, a browser download,
/// an AI agent like the Muse app, a Dropbox or iCloud sync) hands a print to Junction by
/// saving it here, with no integration.
struct WatchFolder: Codable, Identifiable, Equatable {
    var id = UUID()
    var path: String
    /// Shown as "From …" on the queue items it adds.
    var label: String
    var enabled = true
    /// The `FolderAccess` key that remembers the folder (and, in the App Store build, its
    /// security-scoped bookmark).
    var accessKey: String

    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    var name: String { url.lastPathComponent }
}

/// One line of the watch folders' activity list in Settings.
struct WatchEvent: Codable, Identifiable, Equatable {
    enum Outcome: String, Codable { case queued, sliceWindow, failed }
    var id = UUID()
    var date: Date
    var fileName: String
    var folder: String
    var outcome: Outcome
    var detail: String
}

/// Watches the folders in Settings › Watch Folders. Every 2 seconds it looks for new files,
/// waits until a file's size and date stop changing (so a file still being written or
/// synced isn't read half-done), then:
///
/// - G-code (`.gcode`, `.gco`, `.g`) is copied into the Print Queue.
/// - A model (`.stl`, `.obj`, `.3mf`) is copied into Junction's Slicing folder and opened in
///   the Slice window (if that's on), so the user picks settings and slices.
/// - Anything else is left alone.
///
/// Once Junction has its own copy, the original moves into "Added to Junction" inside the
/// watched folder (or to the Trash, if the user chose that). A file Junction can't use moves
/// into "Couldn't Add" with a note saying why, so it's never retried in a loop or lost.
/// Nothing ever prints until the user presses Print.
@MainActor
@Observable
final class WatchFolders {
    static let shared = WatchFolders()

    static let addedSubfolder = "Added to Junction"
    static let failedSubfolder = "Couldn't Add"
    /// Partial downloads and temporary files other apps write before renaming.
    static let partialExtensions: Set<String> = ["part", "partial", "crdownload", "download", "tmp", "temp", "sb"]
    /// Junction Inbox in the home folder, offered as a ready-made folder.
    static var suggestedInbox: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Junction Inbox", isDirectory: true)
    }

    enum AfterAdding: String, CaseIterable, Identifiable {
        case move, trash
        var id: String { rawValue }
        var title: String {
            switch self {
            case .move: "Move it into “\(WatchFolders.addedSubfolder)”"
            case .trash: "Move it to the Trash"
            }
        }
    }

    private(set) var folders: [WatchFolder] = [] { didSet { saveFolders() } }
    private(set) var recent: [WatchEvent] = [] { didSet { saveRecent() } }
    /// Folders that couldn't be read on the last check (moved, deleted, or permission lost).
    private(set) var unreachable: Set<UUID> = []

    var afterAdding: AfterAdding = AfterAdding(rawValue: UserDefaults.standard.string(forKey: Keys.afterAdding) ?? "") ?? .move {
        didSet { UserDefaults.standard.set(afterAdding.rawValue, forKey: Keys.afterAdding) }
    }
    /// Open STL, OBJ and 3MF files in the Slice window (otherwise they're left alone).
    var openModelsInSlice: Bool = UserDefaults.standard.object(forKey: Keys.openModels) as? Bool ?? true {
        didSet { UserDefaults.standard.set(openModelsInSlice, forKey: Keys.openModels) }
    }
    /// Post a notification for each file picked up.
    var notify: Bool = UserDefaults.standard.object(forKey: Keys.notify) as? Bool ?? true {
        didSet { UserDefaults.standard.set(notify, forKey: Keys.notify) }
    }

    private enum Keys {
        static let folders = "watchFolders.list"
        static let recent = "watchFolders.recent"
        static let afterAdding = "watchFolders.afterAdding"
        static let openModels = "watchFolders.openModelsInSlice"
        static let notify = "watchFolders.notify"
        // The single inbox folder of build 128 (PR 14), moved into the list once.
        static let oldInbox = "queue.inboxFolder"
        static let oldInboxSource = "queue.inboxFolderSource"
    }

    /// Size and date of each candidate file on the last check.
    @ObservationIgnored private var lastSeen: [String: FileStamp] = [:]
    /// Files already dealt with this session that couldn't be moved away, so they aren't
    /// added again.
    @ObservationIgnored private var handled: Set<String> = []
    @ObservationIgnored private var timer: Timer?

    private struct FileStamp: Equatable {
        var size: Int
        var modified: Date?
    }

    private init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Keys.folders),
           let saved = try? JSONDecoder().decode([WatchFolder].self, from: data) {
            folders = saved
        } else if let old = FolderAccess.restore(key: Keys.oldInbox) {
            let label = defaults.string(forKey: Keys.oldInboxSource) ?? "Muse"
            folders = [WatchFolder(path: old.path, label: label, accessKey: Keys.oldInbox)]
            saveFolders()
        }
        if let data = defaults.data(forKey: Keys.recent),
           let saved = try? JSONDecoder().decode([WatchEvent].self, from: data) {
            recent = saved
        }
        for folder in folders { _ = FolderAccess.restore(key: folder.accessKey) }
    }

    /// Starts checking the folders. Called once at launch.
    func start() {
        guard timer == nil else { return }
        check()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            Task { @MainActor in WatchFolders.shared.check() }
        }
    }

    // MARK: - Managing folders

    /// Why the last folder couldn't be added, for Settings.
    var lastError: String?

    /// Junction's own folders. Watching one would pick up Junction's own files again.
    static func isJunctionFolder(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let own = [PrintQueue.queueDir, SlicerPaths.root, PrintHistory.doneDir].map {
            $0.standardizedFileURL.resolvingSymlinksInPath().path
        }
        return own.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    @discardableResult
    func addFolder(_ url: URL, label: String? = nil) -> WatchFolder? {
        let path = url.standardizedFileURL.path
        guard !Self.isJunctionFolder(url) else {
            lastError = "\(url.lastPathComponent) holds Junction's own files (the queue, sliced files or the done folder), so it can't be a watch folder."
            return nil
        }
        lastError = nil
        if let existing = folders.first(where: { $0.path == path }) { return existing }
        let folder = WatchFolder(path: path, label: label ?? url.lastPathComponent,
                                 accessKey: "watchFolders.access.\(UUID().uuidString)")
        FolderAccess.save(url, key: folder.accessKey)
        folders.append(folder)
        return folder
    }

    /// Makes ~/Junction Inbox (if needed) and watches it.
    func addSuggestedInbox() {
        let url = Self.suggestedInbox
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addFolder(url)
    }

    func removeFolder(_ id: UUID) {
        guard let folder = folders.first(where: { $0.id == id }) else { return }
        FolderAccess.save(nil, key: folder.accessKey)
        folders.removeAll { $0.id == id }
        unreachable.remove(id)
    }

    func setEnabled(_ id: UUID, _ enabled: Bool) {
        guard let i = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[i].enabled = enabled
    }

    func setLabel(_ id: UUID, _ label: String) {
        guard let i = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[i].label = String(label.prefix(30))
    }

    func clearRecent() { recent = [] }

    /// True when `source` is the label of a watched folder, for the queue's "From …" badge.
    func isFolderLabel(_ source: String) -> Bool {
        folders.contains { $0.label == source }
    }

    // MARK: - Checking

    /// Looks in every enabled folder once.
    func check() {
        var seenNow: [String: FileStamp] = [:]
        for folder in folders where folder.enabled {
            guard let root = FolderAccess.restore(key: folder.accessKey) else {
                unreachable.insert(folder.id)
                continue
            }
            let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey, .contentModificationDateKey]
            guard let entries = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: keys,
                                                                             options: [.skipsHiddenFiles]) else {
                unreachable.insert(folder.id)
                continue
            }
            unreachable.remove(folder.id)
            for url in entries {
                guard !handled.contains(url.path), Self.kind(of: url) != nil,
                      let values = try? url.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true else { continue }
                let stamp = FileStamp(size: values.fileSize ?? 0, modified: values.contentModificationDate)
                // Pick a file up only once it looked the same on the previous check.
                guard stamp.size > 0, lastSeen[url.path] == stamp else {
                    seenNow[url.path] = stamp
                    continue
                }
                ingest(url, from: folder, root: root)
            }
        }
        lastSeen = seenNow
    }

    enum Kind { case gcode, model, slicedProject }

    /// What Junction does with a file, or nil for files it leaves alone.
    static func kind(of url: URL) -> Kind? {
        let ext = url.pathExtension.lowercased()
        if partialExtensions.contains(ext) { return nil }
        if PrintQueue.gcodeExtensions.contains(ext) { return .gcode }
        // Bambu Studio and OrcaSlicer export sliced plates as .gcode.3mf.
        if url.lastPathComponent.lowercased().hasSuffix(".gcode.3mf") { return .slicedProject }
        if Mesh.extensions.contains(ext) { return .model }
        return nil
    }

    private func ingest(_ url: URL, from folder: WatchFolder, root: URL) {
        guard let kind = Self.kind(of: url) else { return }
        let label = folder.label.trimmingCharacters(in: .whitespaces).isEmpty ? folder.name : folder.label
        switch kind {
        case .gcode:
            if let item = PrintQueue.shared.add(url, source: label) {
                finish(url, root: root, folder: folder, outcome: .queued, detail: "Added to the Print Queue as “\(item.name)”.")
            } else {
                fail(url, root: root, folder: folder, reason: PrintQueue.shared.lastError ?? "Junction couldn't copy it.")
            }
        case .model:
            guard openModelsInSlice else {
                // Left where it is; don't look at it again this session.
                handled.insert(url.path)
                return
            }
            do {
                let copy = try copyModel(url)
                SliceSession.shared.open(copy, name: url.deletingPathExtension().lastPathComponent, source: label)
                OpenHandler.openWindow?(id: "slice")
                finish(url, root: root, folder: folder, outcome: .sliceWindow, detail: "Opened in the Slice window. Choose settings and slice it to queue it.")
            } catch {
                fail(url, root: root, folder: folder, reason: "Junction couldn't copy it: \(error.localizedDescription)")
            }
        case .slicedProject:
            fail(url, root: root, folder: folder,
                 reason: "This is a sliced .gcode.3mf project. Junction needs plain G-code: in your slicer, use Export G-code (or Export plate sliced file › G-code) and save that here instead.")
        }
    }

    /// Models stay in Junction's Slicing folder, because slicing reads the file later.
    private func copyModel(_ url: URL) throws -> URL {
        let dir = SlicerPaths.root.appendingPathComponent("Imported", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = Self.unique(dir.appendingPathComponent(url.lastPathComponent))
        try FileManager.default.copyItem(at: url, to: dest)
        return dest
    }

    /// Junction has its own copy: move the original out of the way.
    private func finish(_ url: URL, root: URL, folder: WatchFolder, outcome: WatchEvent.Outcome, detail: String) {
        let fm = FileManager.default
        var moved = false
        switch afterAdding {
        case .trash:
            moved = (try? fm.trashItem(at: url, resultingItemURL: nil)) != nil
        case .move:
            moved = move(url, into: root.appendingPathComponent(Self.addedSubfolder, isDirectory: true)) != nil
        }
        // If it can't be moved (a read-only folder), remember it rather than delete it.
        if !moved { handled.insert(url.path) }
        log(url, folder: folder, outcome: outcome, detail: detail)
        if notify {
            let title = outcome == .queued ? "Added to the Print Queue" : "Ready to slice"
            Notifier.shared.notify(title: title, body: "\(url.lastPathComponent), from \(folder.name).")
        }
    }

    /// Junction can't use it: move it into "Couldn't Add" with a note saying why.
    private func fail(_ url: URL, root: URL, folder: WatchFolder, reason: String) {
        let dir = root.appendingPathComponent(Self.failedSubfolder, isDirectory: true)
        if let dest = move(url, into: dir) {
            let note = dest.deletingPathExtension().appendingPathExtension("txt")
            try? "Junction couldn't add \(url.lastPathComponent):\n\n\(reason)\n".write(to: Self.unique(note), atomically: true, encoding: .utf8)
        } else {
            handled.insert(url.path)
        }
        log(url, folder: folder, outcome: .failed, detail: reason)
        if notify {
            Notifier.shared.notify(title: "Junction couldn't add a file", body: "\(url.lastPathComponent): \(reason)")
        }
    }

    private func move(_ url: URL, into dir: URL) -> URL? {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = Self.unique(dir.appendingPathComponent(url.lastPathComponent))
        return (try? fm.moveItem(at: url, to: dest)) != nil ? dest : nil
    }

    /// `name.ext`, or `name 2.ext`, `name 3.ext`… if that's taken.
    static func unique(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let dir = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        var n = 2
        while true {
            let name = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            let candidate = dir.appendingPathComponent(name)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            n += 1
        }
    }

    private func log(_ url: URL, folder: WatchFolder, outcome: WatchEvent.Outcome, detail: String) {
        let event = WatchEvent(date: Date(), fileName: url.lastPathComponent, folder: folder.name,
                               outcome: outcome, detail: detail)
        recent = Array(([event] + recent).prefix(30))
    }

    // MARK: - Saving

    private func saveFolders() {
        if let data = try? JSONEncoder().encode(folders) {
            UserDefaults.standard.set(data, forKey: Keys.folders)
        }
    }

    private func saveRecent() {
        if let data = try? JSONEncoder().encode(recent) {
            UserDefaults.standard.set(data, forKey: Keys.recent)
        }
    }
}
