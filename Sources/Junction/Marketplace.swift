import Foundation
import Observation
import AppKit
import WebKit

/// The model sites the Model Marketplace opens. Neither has a public API and MakerWorld's
/// terms forbid robots and scraping, so Junction never fetches anything from them on its
/// own: each site is an ordinary browser that the user signs in to and browses, and
/// Junction only keeps the files the user downloads by clicking the site's own buttons.
enum MarketplaceSite: String, CaseIterable, Codable, Identifiable {
    case makerWorld
    case printables

    var id: String { rawValue }

    var title: String {
        switch self {
        case .makerWorld: "MakerWorld"
        case .printables: "Printables"
        }
    }

    var home: URL {
        switch self {
        case .makerWorld: URL(string: "https://makerworld.com/en")!
        case .printables: URL(string: "https://www.printables.com/")!
        }
    }

    var systemImage: String {
        switch self {
        case .makerWorld: "globe.americas"
        case .printables: "globe.europe.africa"
        }
    }

    /// Which site a page belongs to, for favourites saved from either browser.
    static func site(for url: URL) -> MarketplaceSite? {
        let host = url.host()?.lowercased() ?? ""
        if host.hasSuffix("makerworld.com") { return .makerWorld }
        if host.hasSuffix("printables.com") { return .printables }
        return nil
    }
}

/// A page the user starred.
struct MarketplaceFavorite: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var url: URL
    var site: MarketplaceSite
    var addedAt = Date()
}

/// A file the user downloaded in the Marketplace. A zip is unpacked; `models` lists the
/// printable files found in it (or just the file itself).
struct MarketplaceDownload: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    /// The downloaded file (or, for a zip, the folder it was unpacked into).
    var path: String
    /// STL, 3MF, OBJ and G-code files, absolute paths.
    var models: [String]
    var site: MarketplaceSite?
    var pageURL: URL?
    var downloadedAt = Date()

    var fileURL: URL { URL(fileURLWithPath: path) }
    var modelURLs: [URL] { models.map { URL(fileURLWithPath: $0) } }
}

/// State shared by the Model Marketplace window, its sidebar rows and Settings: the browser
/// for each site, favourites and recent downloads (kept in UserDefaults, on this Mac only).
@MainActor
@Observable
final class Marketplace {
    static let shared = Marketplace()

    /// UserDefaults key for Settings › Model Marketplace › Show the Model Marketplace.
    /// Off by default: the Marketplace is a Beta feature.
    nonisolated static let enabledKey = "marketplace.enabled"
    /// Left out of the App Store build until MakerWorld and Printables give permission
    /// (App Store rule 5.2.2).
    nonisolated static var isAvailable: Bool { !Distribution.isAppStore }

    static let downloadsDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Junction/Marketplace/Downloads", isDirectory: true)
    nonisolated static let sliceExtensions: Set<String> = ["stl", "3mf", "obj"]
    /// Slicer models plus G-code (the same extensions as `PrintQueue.gcodeExtensions`).
    nonisolated static let modelExtensions: Set<String> = ["stl", "3mf", "obj", "gcode", "gco", "g"]
    static let maxRecent = 30

    var site: MarketplaceSite = .makerWorld
    private(set) var favorites: [MarketplaceFavorite] = []
    private(set) var recent: [MarketplaceDownload] = []
    /// Shown as a card over the browser after a download finishes.
    var justDownloaded: MarketplaceDownload?
    /// Names of files being downloaded right now.
    private(set) var inProgress: [String] = []
    var lastError: String?

    @ObservationIgnored private var browsers: [MarketplaceSite: MarketplaceBrowser] = [:]
    @ObservationIgnored private let defaults = UserDefaults.standard

    private init() {
        try? FileManager.default.createDirectory(at: Self.downloadsDir, withIntermediateDirectories: true)
        if let raw = defaults.string(forKey: "marketplace.site"), let s = MarketplaceSite(rawValue: raw) { site = s }
        favorites = decode("marketplace.favorites") ?? []
        recent = (decode("marketplace.recent") as [MarketplaceDownload]? ?? [])
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func browser(for site: MarketplaceSite) -> MarketplaceBrowser {
        if let b = browsers[site] { return b }
        let b = MarketplaceBrowser(site: site, library: self)
        browsers[site] = b
        return b
    }

    var currentBrowser: MarketplaceBrowser { browser(for: site) }

    func show(_ site: MarketplaceSite) {
        self.site = site
        defaults.set(site.rawValue, forKey: "marketplace.site")
    }

    /// Opens a page (a favourite) in the right site's browser.
    func open(_ url: URL) {
        let target = MarketplaceSite.site(for: url) ?? site
        show(target)
        browser(for: target).load(url)
    }

    // MARK: Favourites

    func isFavorite(_ url: URL?) -> Bool {
        guard let url else { return false }
        return favorites.contains { $0.url == url }
    }

    func toggleFavorite(title: String, url: URL?) {
        guard let url, let site = MarketplaceSite.site(for: url) else { return }
        if let i = favorites.firstIndex(where: { $0.url == url }) {
            favorites.remove(at: i)
        } else {
            favorites.insert(MarketplaceFavorite(title: Self.cleanTitle(title, site: site), url: url, site: site), at: 0)
        }
        encode(favorites, "marketplace.favorites")
    }

    func removeFavorite(_ id: UUID) {
        favorites.removeAll { $0.id == id }
        encode(favorites, "marketplace.favorites")
    }

    /// "3DBenchy - Free 3D Print Model - MakerWorld" → "3DBenchy".
    private static func cleanTitle(_ title: String, site: MarketplaceSite) -> String {
        var t = title
        for sep in [" | ", " - ", " – ", " · "] {
            if let r = t.range(of: sep) { t = String(t[..<r.lowerBound]) }
        }
        t = t.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? site.title : t
    }

    // MARK: Downloads

    /// A unique place to save a download, named as the site suggests.
    func destination(for suggestedName: String) -> URL {
        let fm = FileManager.default
        let safe = suggestedName.replacingOccurrences(of: "/", with: "-")
        let base = (safe as NSString).deletingPathExtension
        let ext = (safe as NSString).pathExtension
        var url = Self.downloadsDir.appendingPathComponent(safe.isEmpty ? "download" : safe)
        var n = 2
        while fm.fileExists(atPath: url.path) {
            let name = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            url = Self.downloadsDir.appendingPathComponent(name)
            n += 1
        }
        return url
    }

    func downloadStarted(_ name: String) { inProgress.append(name) }

    func downloadFailed(_ name: String, _ error: Error) {
        if let i = inProgress.firstIndex(of: name) { inProgress.remove(at: i) }
        lastError = "Couldn't download \(name): \(error.localizedDescription)"
    }

    /// Called when a download has landed in `downloadsDir`.
    func downloadFinished(_ name: String, at url: URL, site: MarketplaceSite, page: URL?) {
        if let i = inProgress.firstIndex(of: name) { inProgress.remove(at: i) }
        Task {
            let (path, models) = await Task.detached { Self.unpack(url) }.value
            guard !models.isEmpty else {
                lastError = "\(url.lastPathComponent) has no STL, 3MF, OBJ or G-code files in it. It's in the Marketplace downloads folder."
                return
            }
            let item = MarketplaceDownload(name: (url.lastPathComponent as NSString).deletingPathExtension,
                                       path: path.path, models: models.map(\.path),
                                       site: site, pageURL: page)
            recent.insert(item, at: 0)
            if recent.count > Self.maxRecent { recent.removeLast(recent.count - Self.maxRecent) }
            encode(recent, "marketplace.recent")
            lastError = nil
            justDownloaded = item
        }
    }

    func removeRecent(_ id: UUID, deleteFile: Bool) {
        guard let i = recent.firstIndex(where: { $0.id == id }) else { return }
        let item = recent.remove(at: i)
        if deleteFile { try? FileManager.default.trashItem(at: item.fileURL, resultingItemURL: nil) }
        if justDownloaded?.id == id { justDownloaded = nil }
        encode(recent, "marketplace.recent")
    }

    func clearRecent() {
        recent = []
        justDownloaded = nil
        encode(recent, "marketplace.recent")
    }

    /// Signs out of both sites by removing their cookies and cached data.
    func clearWebsiteData() async {
        let store = WKWebsiteDataStore.default()
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        for b in browsers.values { b.goHome() }
    }

    /// A zip is unpacked next to itself (with the system's `ditto`) and searched for model
    /// files. Anything else is returned as is when it's a model file.
    nonisolated static func unpack(_ url: URL) -> (URL, [URL]) {
        let ext = url.pathExtension.lowercased()
        if modelExtensions.contains(ext) { return (url, [url]) }
        guard ext == "zip" else { return (url, []) }
        let folder = url.deletingPathExtension()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", url.path, folder.path]
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return (url, [])
        }
        guard process.terminationStatus == 0 else { return (url, []) }
        try? FileManager.default.removeItem(at: url)
        var models: [URL] = []
        if let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil,
                                                  options: [.skipsHiddenFiles]) {
            for case let file as URL in e
            where modelExtensions.contains(file.pathExtension.lowercased())
                && !file.path.contains("__MACOSX") {
                models.append(file)
            }
        }
        models.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        return (folder, models)
    }

    // MARK: Storage

    private func decode<T: Decodable>(_ key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func encode<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }
}
