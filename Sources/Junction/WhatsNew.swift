import SwiftUI
import AppKit

/// "What's New": on the first launch after a new build is installed, a sheet lists what
/// changed since the build you last opened. The notes come from `docs/WHATS-NEW.md`
/// (bundled by make-app.sh), one `## Build N` section per build, newest first.
enum WhatsNew {
    static let lastSeenKey = "whatsNew.lastSeenBuild"

    static var currentBuild: Int {
        Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
    }

    /// Show the sheet at launch when this build is newer than the last one opened (with no
    /// record yet, as on a first install, it shows the newest build's notes).
    static func shouldShowAtLaunch() -> Bool {
        let current = currentBuild
        guard current > 0 else { return false }
        let lastSeen = UserDefaults.standard.integer(forKey: lastSeenKey)
        return lastSeen < current && !sections(after: lastSeen).isEmpty
    }

    static func markSeen() {
        UserDefaults.standard.set(currentBuild, forKey: lastSeenKey)
    }

    /// (build, markdown body) for every section newer than `build`, newest first.
    static func sections(after build: Int) -> [(build: Int, text: String)] {
        let all = parse(AboutView.document("WHATS-NEW"))
        return all.filter { $0.build > build }
    }

    static func parse(_ text: String) -> [(build: Int, text: String)] {
        var out: [(Int, String)] = []
        var current: Int?
        var lines: [String] = []
        func flush() {
            if let c = current { out.append((c, lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))) }
            lines = []
        }
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("## Build "),
               let n = Int(line.dropFirst(9).prefix(while: { $0.isNumber })) {
                flush()
                current = n
            } else if current != nil {
                lines.append(line)
            }
        }
        flush()
        return out
    }
}

struct WhatsNewSheet: View {
    /// Show notes for builds after this one (the build last opened).
    let since: Int
    let onClose: () -> Void
    @Environment(\.openWindow) private var openWindow

    private var sections: [(build: Int, text: String)] {
        let newer = WhatsNew.sections(after: since)
        if newer.isEmpty || since == 0 {
            return Array(WhatsNew.parse(AboutView.document("WHATS-NEW")).prefix(1))
        }
        return Array(newer.prefix(6))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text("What's New in Junction").font(.title2.weight(.semibold))
                    Text(AboutView.versionText).font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(sections, id: \.build) { s in
                        VStack(alignment: .leading, spacing: 6) {
                            if sections.count > 1 {
                                Text("Build \(s.build)").font(.headline).foregroundStyle(.secondary)
                            }
                            MarkdownView(text: s.text)
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Button("All Release Notes…") {
                    onClose()
                    AboutWindow.open(.releaseNotes, openWindow)
                }
                Spacer()
                Button("Continue") { onClose() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 560, height: 520)
    }
}

/// Help → What's New in Junction.
struct WhatsNewMenuButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("What's New in Junction") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                NotificationCenter.default.post(name: .junctionShowWhatsNew, object: nil)
            }
        }
    }
}

extension Notification.Name {
    static let junctionShowWhatsNew = Notification.Name("JunctionShowWhatsNew")
}
