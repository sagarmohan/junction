import SwiftUI
import AppKit

/// The intro video: a narrated tour of Junction, hosted online (unlisted on YouTube) so it
/// doesn't add 25 MB to the app. Watch the tour opens it in the default browser.
enum VideoWindow {
    static let url = URL(string: "https://youtu.be/-yufihGzJeA")!

    @MainActor
    static func open(_ openWindow: OpenWindowAction? = nil) {
        NSWorkspace.shared.open(url)
    }
}

/// Help › Watch the Junction Tour.
struct VideoMenuButton: View {
    var body: some View {
        Button("Watch the Junction Tour") { VideoWindow.open() }
    }
}

/// A labelled button that opens the video, for About and the Guide.
struct WatchVideoButton: View {
    var body: some View {
        Button { VideoWindow.open() } label: {
            Label("Watch the tour", systemImage: "play.rectangle.fill")
        }
    }
}
