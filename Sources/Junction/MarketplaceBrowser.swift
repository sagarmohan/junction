import Foundation
import Observation
import AppKit
import WebKit

/// One site's browser in the Model Marketplace: a WKWebView that keeps its sign-in in the
/// app's normal website data store, and turns the site's downloads into files Junction keeps.
///
/// It only loads what the user navigates to. Junction never loads pages or files by
/// itself, so it behaves like any browser as far as the sites are concerned.
@MainActor
@Observable
final class MarketplaceBrowser: NSObject {
    let site: MarketplaceSite
    let webView: WKWebView

    private(set) var title = ""
    private(set) var url: URL?
    private(set) var isLoading = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var progress = 0.0

    @ObservationIgnored private weak var library: Marketplace?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    /// Downloads in flight: the file name and the page it came from.
    @ObservationIgnored private var downloads: [ObjectIdentifier: (name: String, dest: URL, page: URL?)] = [:]
    @ObservationIgnored private var popups: [NSWindow] = []

    init(site: MarketplaceSite, library: Marketplace) {
        self.site = site
        self.library = library
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.applicationNameForUserAgent = "Junction"
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        webView = WKWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        observe()
        webView.load(URLRequest(url: site.home))
    }

    private func observe() {
        func watch<V>(_ path: KeyPath<WKWebView, V>) -> NSKeyValueObservation {
            webView.observe(path, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.refresh() }
            }
        }
        observations = [watch(\.title), watch(\.url), watch(\.isLoading),
                        watch(\.canGoBack), watch(\.canGoForward), watch(\.estimatedProgress)]
    }

    private func refresh() {
        title = webView.title ?? ""
        url = webView.url
        isLoading = webView.isLoading
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        progress = webView.estimatedProgress
    }

    // MARK: Navigation

    func load(_ url: URL) { webView.load(URLRequest(url: url)) }
    func goHome() { load(site.home) }
    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }
    func reload() {
        if isLoading { webView.stopLoading() } else { webView.reload() }
    }

    func openInBrowser() {
        NSWorkspace.shared.open(url ?? site.home)
    }

    /// Typed into the address field: a URL, or a search on this site.
    func go(to text: String) {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        if let u = URL(string: t), u.scheme == "https" || u.scheme == "http" {
            load(u)
        } else if t.contains("."), !t.contains(" "), let u = URL(string: "https://" + t) {
            load(u)
        } else {
            var c = URLComponents(url: site.home, resolvingAgainstBaseURL: false)!
            switch site {
            case .makerWorld:
                c.path = "/en/search/models"
                c.queryItems = [URLQueryItem(name: "keyword", value: t)]
            case .printables:
                c.path = "/search/models"
                c.queryItems = [URLQueryItem(name: "q", value: t)]
            }
            if let u = c.url { load(u) }
        }
    }

    /// "Open in Bambu Studio / PrusaSlicer" links carry the file's web address in a
    /// `file=` parameter. Download that file instead, as if the user had clicked Download.
    fileprivate static func slicerLinkFile(_ url: URL) -> URL? {
        let schemes: Set<String> = ["bambustudio", "bambustudioopen", "orcaslicer", "prusaslicer", "cura"]
        guard let scheme = url.scheme?.lowercased(), schemes.contains(scheme) else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let raw = items.first { $0.name.lowercased() == "file" }?.value
            ?? url.absoluteString.components(separatedBy: "file=").dropFirst().first
        guard let raw, let file = URL(string: raw.removingPercentEncoding ?? raw),
              file.scheme == "https" else { return nil }
        return file
    }

    fileprivate func startDownload(_ download: WKDownload) {
        download.delegate = self
    }
}

// MARK: - WKNavigationDelegate

extension MarketplaceBrowser: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let target = navigationAction.request.url else { return decisionHandler(.allow) }
        if let file = Self.slicerLinkFile(target) {
            decisionHandler(.cancel)
            webView.startDownload(using: URLRequest(url: file)) { [weak self] download in
                self?.startDownload(download)
            }
            return
        }
        if navigationAction.shouldPerformDownload {
            return decisionHandler(.download)
        }
        if let scheme = target.scheme?.lowercased(), !["http", "https", "about", "blob", "data"].contains(scheme) {
            // mailto: and other apps' links open outside Junction.
            decisionHandler(.cancel)
            if navigationAction.navigationType == .linkActivated { NSWorkspace.shared.open(target) }
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let disposition = (navigationResponse.response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition")?.lowercased() ?? ""
        let ext = navigationResponse.response.url?.pathExtension.lowercased() ?? ""
        if !navigationResponse.canShowMIMEType || disposition.hasPrefix("attachment")
            || Marketplace.modelExtensions.contains(ext) || ext == "zip" {
            decisionHandler(.download)
        } else {
            decisionHandler(.allow)
        }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        startDownload(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        startDownload(download)
    }
}

// MARK: - WKDownloadDelegate

extension MarketplaceBrowser: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        guard let library else { return completionHandler(nil) }
        let dest = library.destination(for: suggestedFilename)
        downloads[ObjectIdentifier(download)] = (suggestedFilename, dest, url)
        library.downloadStarted(suggestedFilename)
        completionHandler(dest)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let info = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
        library?.downloadFinished(info.name, at: info.dest, site: site, page: info.page)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let info = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
        library?.downloadFailed(info.name, error)
    }
}

// MARK: - WKUIDelegate

extension MarketplaceBrowser: WKUIDelegate {
    /// Sign-in pages (Apple, email links) often open a pop-up that talks back to the page
    /// that opened it, so it gets a real window with the same configuration.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let popup = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 680), configuration: configuration)
        popup.navigationDelegate = self
        popup.uiDelegate = self
        let window = NSWindow(contentRect: popup.frame, styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = site.title
        window.contentView = popup
        window.center()
        window.makeKeyAndOrderFront(nil)
        popups.append(window)
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) {
        popups.removeAll { window in
            guard window.contentView === webView else { return false }
            window.close()
            return true
        }
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.begin { response in
            completionHandler(response == .OK ? panel.urls : nil)
        }
    }
}
