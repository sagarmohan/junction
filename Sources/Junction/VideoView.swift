import SwiftUI
import AVKit

/// The intro video: a narrated tour of Junction, bundled into the app as `Junction-Tour.mp4`.
struct VideoView: View {
    static let resource = "Junction-Tour"

    @State private var player: AVPlayer?

    static var url: URL? { Bundle.main.url(forResource: resource, withExtension: "mp4") }

    var body: some View {
        Group {
            if let player {
                PlayerView(player: player)
            } else {
                ContentUnavailableView(
                    "Video not available",
                    systemImage: "play.rectangle",
                    description: Text("The tour video is bundled into Junction.app by make-app.sh. It isn't available when running with swift run.")
                )
            }
        }
        .frame(minWidth: 640, idealWidth: 960, minHeight: 360, idealHeight: 540)
        .onAppear {
            if player == nil, let url = VideoView.url { player = AVPlayer(url: url) }
            player?.play()
        }
        .onDisappear { player?.pause() }
    }
}

/// AppKit's AVPlayerView. SwiftUI's VideoPlayer lives in a separate overlay library
/// (_AVKit_SwiftUI) that a SwiftPM-built app can't load reliably: it crashed Junction
/// (build 90) as soon as the video window opened.
private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}

/// Opens the video window.
enum VideoWindow {
    @MainActor
    static func open(_ openWindow: OpenWindowAction) {
        openWindow(id: "video")
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Help › Watch the Junction Tour.
struct VideoMenuButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Watch the Junction Tour") { VideoWindow.open(openWindow) }
    }
}

/// A labelled button that opens the video, for About and the Guide.
struct WatchVideoButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button { VideoWindow.open(openWindow) } label: {
            Label("Watch the tour", systemImage: "play.rectangle.fill")
        }
    }
}
