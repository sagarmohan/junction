import SwiftUI
import AppKit
import WebKit

/// Printer → Model Marketplace… (id "marketplace"): MakerWorld and Printables in Junction's own
/// browser, with favourites and recent downloads in a sidebar. A downloaded model goes to
/// the Slice window; downloaded G-code goes to the print queue.
struct MarketplaceView: View {
    @State private var library = Marketplace.shared
    @Environment(\.openWindow) private var openWindow
    @AppStorage("marketplace.autoSlice") private var autoSlice = false
    @AppStorage(Marketplace.enabledKey) private var enabled = false
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var address = ""
    @State private var handoffNote: String?

    var body: some View {
        let browser = library.currentBrowser
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            ZStack(alignment: .bottomTrailing) {
                WebViewHost(webView: browser.webView)
                    .ignoresSafeArea()
                if browser.isLoading {
                    VStack {
                        ProgressView(value: browser.progress)
                            .progressViewStyle(.linear)
                        Spacer()
                    }
                }
                cards
                    .padding(20)
            }
        }
        .toolbar { toolbar(browser) }
        .navigationTitle(browser.title.isEmpty ? library.site.title : browser.title)
        .frame(minWidth: 980, minHeight: 640)
        .onAppear { address = browser.url?.absoluteString ?? "" }
        // Turning the Marketplace off in Settings closes its window too.
        .onChange(of: enabled) { _, on in if !on { dismissWindow(id: "marketplace") } }
        .onChange(of: browser.url) { _, new in address = new?.absoluteString ?? "" }
        .onChange(of: library.site) { _, _ in address = library.currentBrowser.url?.absoluteString ?? "" }
        .onChange(of: library.justDownloaded) { _, item in
            guard autoSlice, let item, item.models.count == 1 else { return }
            handoffNote = MarketplaceHandoff.send(item.modelURLs[0], from: item, openWindow: openWindow)
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        List {
            Section {
                ForEach(MarketplaceSite.allCases) { site in
                    Button {
                        library.show(site)
                    } label: {
                        Label(site.title, systemImage: site.systemImage)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .fontWeight(library.site == site ? .semibold : .regular)
                    .listRowBackground(library.site == site ? Color.accentColor.opacity(0.15) : nil)
                }
            } header: {
                HStack(spacing: 6) {
                    Text("Sites")
                    Spacer()
                    BetaBadge()
                }
            }
            Section("Favorites") {
                if library.favorites.isEmpty {
                    Text("Click ☆ on a model's page to keep it here.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(library.favorites) { fav in
                    Button { library.open(fav.url) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(fav.title).lineLimit(1)
                            Text(fav.site.title).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Open in Browser") { NSWorkspace.shared.open(fav.url) }
                        Button("Remove from Favorites") { library.removeFavorite(fav.id) }
                    }
                }
            }
            Section("Recent downloads") {
                if library.recent.isEmpty {
                    Text("Files you download here show up in this list.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(library.recent) { item in
                    Button { library.justDownloaded = item } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name).lineLimit(1)
                            Text("\(item.site?.title ?? "Download") · \(item.downloadedAt.formatted(.relative(presentation: .named)))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if item.models.count == 1 {
                            Button(MarketplaceHandoff.actionTitle(for: item.modelURLs[0])) {
                                handoffNote = MarketplaceHandoff.send(item.modelURLs[0], from: item, openWindow: openWindow)
                            }
                        }
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.fileURL]) }
                        if let page = item.pageURL {
                            Button("Open Model Page") { library.open(page) }
                        }
                        Divider()
                        Button("Remove from List") { library.removeRecent(item.id, deleteFile: false) }
                        Button("Move to Trash") { library.removeRecent(item.id, deleteFile: true) }
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private func toolbar(_ browser: MarketplaceBrowser) -> some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            BetaBadge()
                .help("The Model Marketplace is a Beta feature. Turn it off in Settings › Marketplace.")
        }
        ToolbarItemGroup(placement: .navigation) {
            Button { browser.goBack() } label: { Image(systemName: "chevron.left") }
                .disabled(!browser.canGoBack)
                .help("Back")
            Button { browser.goForward() } label: { Image(systemName: "chevron.right") }
                .disabled(!browser.canGoForward)
                .help("Forward")
            Button { browser.reload() } label: {
                Image(systemName: browser.isLoading ? "xmark" : "arrow.clockwise")
            }
            .help(browser.isLoading ? "Stop" : "Reload")
            Button { browser.goHome() } label: { Image(systemName: "house") }
                .help("\(library.site.title) home")
        }
        ToolbarItem(placement: .principal) {
            TextField("Search \(library.site.title) or enter an address", text: $address)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 320, idealWidth: 520)
                .onSubmit { browser.go(to: address) }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            let starred = library.isFavorite(browser.url)
            Button { library.toggleFavorite(title: browser.title, url: browser.url) } label: {
                Image(systemName: starred ? "star.fill" : "star")
                    .foregroundStyle(starred ? Color.yellow : Color.primary)
            }
            .disabled(browser.url.flatMap(MarketplaceSite.site(for:)) == nil)
            .help(starred ? "Remove from Favorites" : "Add to Favorites")
            Button { browser.openInBrowser() } label: { Image(systemName: "safari") }
                .help("Open this page in your web browser")
        }
    }

    // MARK: Cards over the page

    @ViewBuilder
    private var cards: some View {
        VStack(alignment: .trailing, spacing: 10) {
            if !library.inProgress.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Downloading \(library.inProgress.joined(separator: ", "))…")
                        .lineLimit(1)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            }
            if let error = library.lastError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(error).fixedSize(horizontal: false, vertical: true)
                    Button { library.lastError = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                }
                .frame(maxWidth: 400, alignment: .leading)
                .padding(14)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            }
            if let note = handoffNote {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(note)
                    Button { handoffNote = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                .task(id: note) {
                    try? await Task.sleep(for: .seconds(4))
                    if handoffNote == note { handoffNote = nil }
                }
            }
            if let item = library.justDownloaded {
                DownloadCard(item: item) { url in
                    handoffNote = MarketplaceHandoff.send(url, from: item, openWindow: openWindow)
                    library.justDownloaded = nil
                } onClose: {
                    library.justDownloaded = nil
                }
            }
        }
    }
}

/// "Downloaded 3DBenchy.3mf · What next?" shown over the page after a download.
private struct DownloadCard: View {
    let item: MarketplaceDownload
    let onSend: (URL) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Downloaded \(item.name)").font(.headline).lineLimit(1)
                Spacer()
                Text(item.site?.title ?? "").font(.caption).foregroundStyle(.secondary)
                Button(action: onClose) { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("Close")
            }
            if item.models.count == 1 {
                let url = item.modelURLs[0]
                Text(sizeLine(url)).font(.callout).foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    Button(MarketplaceHandoff.actionTitle(for: url)) { onSend(url) }
                        .keyboardShortcut(.defaultAction)
                }
            } else {
                Text("\(item.models.count) files. Pick one to print:")
                    .font(.callout).foregroundStyle(.secondary)
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(item.modelURLs, id: \.self) { url in
                            HStack {
                                Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Button(MarketplaceHandoff.actionTitle(for: url)) { onSend(url) }
                                    .controlSize(.small)
                            }
                        }
                    }
                }
                .frame(maxHeight: 180)
                HStack {
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.fileURL]) }
                }
            }
        }
        .padding(16)
        .frame(width: 400)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .shadow(radius: 12, y: 4)
    }

    private func sizeLine(_ url: URL) -> String {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
        return "\(url.lastPathComponent) · \(size)"
    }
}

/// Hosts a site's WKWebView. The web view is moved into a fresh container when the site
/// changes, so each site keeps its page and history.
private struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ container: NSView, context: Context) {
        guard webView.superview !== container else { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        webView.removeFromSuperview()
        webView.frame = container.bounds
        webView.autoresizingMask = [.width, .height]
        container.addSubview(webView)
    }
}

// MARK: - Hand-off to slicing and the queue

/// Sends a downloaded file onward: STL, 3MF and OBJ to the Slice window (window id "slice",
/// which listens for `openForSlicing`), G-code straight to the print queue.
@MainActor
enum MarketplaceHandoff {
    static let openForSlicing = Notification.Name("JunctionOpenModelForSlicing")

    static func actionTitle(for url: URL) -> String {
        PrintQueue.gcodeExtensions.contains(url.pathExtension.lowercased()) ? "Add to Print Queue" : "Open in Slice"
    }

    /// Returns a short note for the user about where the file went.
    @discardableResult
    static func send(_ url: URL, from item: MarketplaceDownload, openWindow: OpenWindowAction) -> String? {
        let name = url.deletingPathExtension().lastPathComponent
        let source = item.site?.title ?? "Model Marketplace"
        let ext = url.pathExtension.lowercased()
        if PrintQueue.gcodeExtensions.contains(ext) {
            let note = item.pageURL.map { "Downloaded from \($0.absoluteString)" }
            guard PrintQueue.shared.add(url, name: name, note: note, source: source) != nil else {
                Marketplace.shared.lastError = PrintQueue.shared.lastError
                return nil
            }
            return "Added \(name) to the Print Queue."
        }
        guard Marketplace.sliceExtensions.contains(ext) else { return nil }
        openWindow(id: "slice")
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.post(name: openForSlicing, object: nil,
                                        userInfo: ["url": url, "name": name, "source": source])
        return "Opened \(name) in Slice."
    }
}

// MARK: - Entry points for the main window, menus and Settings

/// Rows for the main window's "Marketplace" sidebar section: one per site. Each opens the
/// Model Marketplace window on that site.
/// A small "BETA" capsule for features that are still rough (the Model Marketplace).
struct BetaBadge: View {
    var body: some View {
        Text("BETA")
            .font(.system(size: 9, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(.orange)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(Color.orange.opacity(0.15)))
            .overlay(Capsule().strokeBorder(Color.orange.opacity(0.5), lineWidth: 0.5))
            .accessibilityLabel("Beta")
            .fixedSize()
    }
}

struct MarketplaceSidebarRow: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ForEach(MarketplaceSite.allCases) { site in
            Button {
                Marketplace.shared.show(site)
                openWindow(id: "marketplace")
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Label(site.title, systemImage: site.systemImage)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// Printer → Model Marketplace (Beta)… (⇧⌘L), shown only when the Marketplace is turned on.
struct MarketplaceMenuButton: View {
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Marketplace.enabledKey) private var enabled = false

    var body: some View {
        if enabled && Marketplace.isAvailable {
            Button("Model Marketplace (Beta)…") {
                openWindow(id: "marketplace")
                NSApp.activate(ignoringOtherApps: true)
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
        }
    }
}

/// The "Model Marketplace" section of Settings: the on/off switch (off by default), then
/// the Marketplace's own options while it's on.
struct MarketplaceSettingsSection: View {
    @AppStorage(Marketplace.enabledKey) private var enabled = false
    @AppStorage("marketplace.autoSlice") private var autoSlice = false
    @State private var confirmSignOut = false
    @State private var signedOut = false

    var body: some View {
        Section {
            Toggle("Show the Model Marketplace", isOn: $enabled)
            if enabled { options }
        } header: {
            HStack(spacing: 6) {
                Text("Model Marketplace")
                BetaBadge()
            }
        } footer: {
            Text(enabled
                 ? "MakerWorld and Printables open in Junction's own browser. Junction only keeps files you download by clicking the site's Download button. Favourites and recent downloads stay on this Mac."
                 : "Browse MakerWorld and Printables inside Junction. It's a Beta feature and still rough, so it's hidden until you turn it on.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var options: some View {
        Toggle("Open a downloaded model in Slice right away", isOn: $autoSlice)
        LabeledContent("Downloads folder") {
            HStack {
                Text(Marketplace.downloadsDir.path(percentEncoded: false))
                    .lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(.secondary)
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([Marketplace.downloadsDir])
                }
            }
        }
        LabeledContent("Accounts") {
            HStack {
                if signedOut { Text("Signed out").foregroundStyle(.secondary) }
                Button("Sign Out of MakerWorld and Printables…") { confirmSignOut = true }
            }
        }
        .confirmationDialog("Sign out of MakerWorld and Printables?", isPresented: $confirmSignOut) {
            Button("Sign Out", role: .destructive) {
                Task {
                    await Marketplace.shared.clearWebsiteData()
                    signedOut = true
                }
            }
        } message: {
            Text("This removes the sites' cookies and cached pages from Junction. Your favourites and downloads stay.")
        }
    }
}
