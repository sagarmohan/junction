import Foundation
import AppKit

/// Remembers folders the user picks in Settings (the sliced files folder and the done
/// folder). In the App Store build Junction is sandboxed, so it can only reach a folder
/// outside its own container after the user picks it; a security-scoped bookmark saved
/// next to the path keeps that access after a restart. The download build stores the path
/// only, as before.
enum FolderAccess {
    /// Folders currently opened for access, by settings key.
    nonisolated(unsafe) private static var open: [String: URL] = [:]
    private static let lock = NSLock()

    private static func bookmarkKey(_ key: String) -> String { key + ".bookmark" }

    /// Saves (or with nil, forgets) the folder under `key`.
    static func save(_ url: URL?, key: String) {
        let defaults = UserDefaults.standard
        stop(key)
        guard let url else {
            defaults.removeObject(forKey: key)
            defaults.removeObject(forKey: bookmarkKey(key))
            return
        }
        defaults.set(url.path, forKey: key)
        guard Distribution.isAppStore else { return }
        if let data = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            defaults.set(data, forKey: bookmarkKey(key))
        }
        start(url, key: key)
    }

    /// The saved folder, or nil if there isn't one. In the App Store build, also nil when
    /// the sandbox no longer lets Junction in; the user then picks the folder again.
    static func restore(key: String) -> URL? {
        let defaults = UserDefaults.standard
        guard let path = defaults.string(forKey: key), !path.isEmpty else { return nil }
        guard Distribution.isAppStore else { return URL(fileURLWithPath: path, isDirectory: true) }
        lock.lock(); let already = open[key]; lock.unlock()
        if let already { return already }
        guard let data = defaults.data(forKey: bookmarkKey(key)) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope,
                                 relativeTo: nil, bookmarkDataIsStale: &stale),
              start(url, key: key) else { return nil }
        if stale, let fresh = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            defaults.set(fresh, forKey: bookmarkKey(key))
        }
        return url
    }

    @discardableResult
    private static func start(_ url: URL, key: String) -> Bool {
        guard url.startAccessingSecurityScopedResource() else { return false }
        lock.lock(); open[key] = url; lock.unlock()
        return true
    }

    private static func stop(_ key: String) {
        lock.lock(); let url = open.removeValue(forKey: key); lock.unlock()
        url?.stopAccessingSecurityScopedResource()
    }
}

/// SD cards in a Mac card reader, in the App Store build. The sandbox only lets Junction
/// write to a card after the user picks it once in an Open panel; the grant is kept as a
/// bookmark per card (by volume UUID), so the same card isn't asked about again.
@MainActor
enum CardAccess {
    struct Cancelled: LocalizedError {
        var errorDescription: String? { "Junction needs your permission to use this card." }
    }

    private static func key(for volume: URL) -> String {
        let uuid = (try? volume.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString) ?? volume.lastPathComponent
        return "cardAccess." + uuid
    }

    /// Opens the card for writing. Call `stopAccessingSecurityScopedResource()` on the
    /// result when done. Returns nil in the download build, which needs no permission.
    static func open(_ volume: URL) throws -> URL? {
        guard Distribution.isAppStore else { return nil }
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: key(for: volume)) {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope,
                                  relativeTo: nil, bookmarkDataIsStale: &stale),
               url.startAccessingSecurityScopedResource() {
                if stale, let fresh = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
                    defaults.set(fresh, forKey: key(for: volume))
                }
                return url
            }
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = volume
        panel.prompt = "Allow"
        panel.message = "Allow Junction to copy prints to \(volume.lastPathComponent). Press Allow with the card selected. Junction asks once per card."
        guard panel.runModal() == .OK, let picked = panel.url else { throw Cancelled() }
        guard let data = try? picked.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) else {
            throw Cancelled()
        }
        defaults.set(data, forKey: key(for: volume))
        _ = picked.startAccessingSecurityScopedResource()
        return picked
    }
}
