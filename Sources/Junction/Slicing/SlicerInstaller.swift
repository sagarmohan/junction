import Foundation
import Observation

/// Downloads the latest official macOS release of a slicer from its GitHub releases,
/// checks its code signature, and copies the app to /Applications (or ~/Applications if
/// /Applications isn't writable).
@MainActor
@Observable
final class SlicerInstaller {
    static let shared = SlicerInstaller()

    enum State: Equatable {
        case idle
        case finding
        case downloading(version: String, done: Int64, total: Int64)
        case installing(version: String)
        case installed(URL)
        case failed(String)
    }

    private(set) var state: State = .idle
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var download: URLSessionDownloadTask?

    var isBusy: Bool {
        switch state {
        case .finding, .downloading, .installing: return true
        default: return false
        }
    }

    func install(_ kind: SlicerKind) {
        guard !isBusy else { return }
        task = Task { await run(kind) }
    }

    func cancel() {
        download?.cancel()
        task?.cancel()
        state = .idle
    }

    private func run(_ kind: SlicerKind) async {
        state = .finding
        do {
            let release = try await Self.latestRelease(kind)
            state = .downloading(version: release.version, done: 0, total: release.size)
            let dmg = try await fetch(release.url, version: release.version, total: release.size)
            defer { try? FileManager.default.removeItem(at: dmg) }
            try Task.checkCancellation()
            state = .installing(version: release.version)
            let app = try await Self.installApp(from: dmg)
            state = .installed(app)
            SlicerIntegration.shared.useApp(app)
        } catch is CancellationError {
            state = .idle
        } catch let error as URLError where error.code == .cancelled {
            state = .idle
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    // MARK: - Finding the release

    struct Release {
        var version: String
        var url: URL
        var size: Int64
    }

    static func latestRelease(_ kind: SlicerKind) async throws -> Release {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(kind.githubRepo)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Junction", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let assets = json["assets"] as? [[String: Any]] else {
            throw SlicerError(message: "Couldn't reach GitHub to find the latest \(kind.name).")
        }
        let tag = (json["tag_name"] as? String) ?? ""
        let version = tag.replacingOccurrences(of: "version_", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "vV"))

        let dmgs = assets.filter {
            let name = ($0["name"] as? String ?? "").lowercased()
            return name.hasSuffix(".dmg") && name.contains("mac")
        }
        #if arch(arm64)
        let preferred = ["universal", "arm64", "arm"]
        #else
        let preferred = ["universal", "x86_64", "intel"]
        #endif
        let pick = preferred.lazy.compactMap { word in
            dmgs.first { ($0["name"] as? String ?? "").lowercased().contains(word) }
        }.first ?? dmgs.first
        guard let pick, let link = pick["browser_download_url"] as? String, let url = URL(string: link) else {
            throw SlicerError(message: "The latest \(kind.name) release has no macOS download.")
        }
        return Release(version: version.isEmpty ? tag : version, url: url, size: (pick["size"] as? NSNumber)?.int64Value ?? 0)
    }

    // MARK: - Downloading

    private func fetch(_ url: URL, version: String, total: Int64) async throws -> URL {
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("junction-slicer-\(UUID().uuidString).dmg")
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
                let task = URLSession.shared.downloadTask(with: url) { temp, response, error in
                    if let error { cont.resume(throwing: error); return }
                    guard let temp, (response as? HTTPURLResponse)?.statusCode == 200 else {
                        cont.resume(throwing: SlicerError(message: "The download failed."))
                        return
                    }
                    do {
                        try FileManager.default.moveItem(at: temp, to: dest)
                        cont.resume(returning: dest)
                    } catch {
                        cont.resume(throwing: error)
                    }
                }
                self.download = task
                task.resume()
                Task { @MainActor [weak self] in
                    while let self, task.state == .running {
                        let done = task.countOfBytesReceived
                        let expected = task.countOfBytesExpectedToReceive > 0 ? task.countOfBytesExpectedToReceive : total
                        self.state = .downloading(version: version, done: done, total: expected)
                        try? await Task.sleep(for: .milliseconds(250))
                    }
                }
            }
        } onCancel: {
            Task { @MainActor in self.download?.cancel() }
        }
    }

    // MARK: - Installing

    /// Mounts the disk image, checks the app's signature and copies it into Applications.
    static func installApp(from dmg: URL) async throws -> URL {
        let fm = FileManager.default
        let mount = fm.temporaryDirectory.appendingPathComponent("junction-mount-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        let hdiutil = URL(fileURLWithPath: "/usr/bin/hdiutil")
        let attach = await ProcessRunner.run(hdiutil, ["attach", "-nobrowse", "-readonly", "-noautoopen",
                                                       "-mountpoint", mount.path, dmg.path], timeout: 180)
        guard attach.status == 0 else {
            throw SlicerError(message: "The disk image couldn't be opened.", log: attach.output)
        }
        defer {
            Task.detached {
                _ = await ProcessRunner.run(hdiutil, ["detach", mount.path, "-force"], timeout: 60)
                try? FileManager.default.removeItem(at: mount)
            }
        }

        guard let source = try fm.contentsOfDirectory(at: mount, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" }) else {
            throw SlicerError(message: "The disk image has no app in it.")
        }
        let verify = await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/codesign"), ["--verify", source.path], timeout: 180)
        guard verify.status == 0 else {
            throw SlicerError(message: "\(source.lastPathComponent) isn't properly signed, so Junction didn't install it.",
                              log: verify.output)
        }

        let ditto = URL(fileURLWithPath: "/usr/bin/ditto")
        let homeApps = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        for dir in [URL(fileURLWithPath: "/Applications", isDirectory: true), homeApps] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            guard fm.isWritableFile(atPath: dir.path) else { continue }
            let dest = dir.appendingPathComponent(source.lastPathComponent)
            if fm.fileExists(atPath: dest.path) {
                // Keep the old copy in the Trash rather than deleting it.
                guard (try? fm.trashItem(at: dest, resultingItemURL: nil)) != nil else { continue }
            }
            let copy = await ProcessRunner.run(ditto, [source.path, dest.path], timeout: 300)
            if copy.status == 0 { return dest }
        }
        throw SlicerError(message: "Junction couldn't copy the app into Applications.")
    }
}
