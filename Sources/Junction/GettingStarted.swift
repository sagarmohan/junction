import SwiftUI
import AppKit

/// "Getting Started": a short set of cards shown the first time Junction ever opens (in
/// place of What's New and the launch screen), and again from Help › Getting Started.
/// The drawings are in `SketchArt.swift` / `GettingStartedArt.swift`.
enum GettingStarted {
    static let seenKey = "gettingStarted.seen"

    /// A fresh install: these cards have never been shown and no build has been opened
    /// before (people updating from an older build get What's New instead).
    static func shouldShowAtLaunch() -> Bool {
        let d = UserDefaults.standard
        return !d.bool(forKey: seenKey) && d.integer(forKey: WhatsNew.lastSeenKey) == 0
    }

    static func markSeen() {
        UserDefaults.standard.set(true, forKey: seenKey)
    }

    enum Action: Hashable {
        case slicerSettings, printQueue, claude, tour, guide
    }

    struct Card: Identifiable {
        let id: String
        let art: SketchArt
        let title: String
        let body: String
        var tips: [String] = []
        var actions: [Action] = []
    }

    static let cards: [Card] = [
        Card(id: "welcome", art: .welcome, title: "Welcome to Junction",
             body: "Junction connects your Mac to your Ender 3 V2 3D Printer over a USB cable. It shows each print as it happens, keeps a queue of what to print next and puts files on the printer for you. Claude can even design prints for you. Setup takes a few minutes."),
        Card(id: "ready", art: .ready, title: "Plug in the printer and add an SD card",
             body: "Connect the printer to your Mac with a USB cable and switch the printer on. Then push an empty SD card all the way into the printer's card slot. The Ender 3 V2 3D Printer takes a microSD card.",
             tips: ["Use a data cable. A charge-only cable won't show up as a port.",
                    "Junction copies each print onto the card, so the print keeps going even if your Mac sleeps."]),
        Card(id: "connect", art: .connect, title: "Connect to the printer",
             body: "Open the connection row at the bottom of the sidebar, choose the port named usbserial-…, and press Connect. The dot turns green and temperatures start to arrive. Next time, Junction connects by itself.",
             tips: ["Connecting never restarts the printer, so it's safe even in the middle of a print."]),
        Card(id: "claude", art: .claude, title: "Ask Claude for something to print",
             body: "The easiest way to start. Connect Junction to Claude, then describe what you'd like, such as a 20 mm calibration cube. Claude designs it and sends ready-to-print G-code straight to your Print Queue. No slicing needed.",
             tips: ["Claude can never start a print. You press Print."],
             actions: [.claude]),
        Card(id: "print", art: .print, title: "Print from the queue",
             body: "Press Print on a file in the queue and Junction puts it on the printer's SD card over USB, then starts it from the card. Copying takes a few minutes, but once the print starts your Mac can sleep or unplug.",
             tips: ["Junction never heats, moves or starts anything until you press a button."],
             actions: [.printQueue]),
        Card(id: "slice", art: .slice, title: "Slice your own models (optional)",
             body: "Have a 3D model file of your own, say from a model site? Junction can slice it into G-code with the free PrusaSlicer or OrcaSlicer, which it downloads for you. You don't need a slicer to print what Claude makes.",
             tips: ["Already have G-code? Drag it into the Print Queue."],
             actions: [.slicerSettings]),
        Card(id: "done", art: .done, title: "You're ready to print",
             body: "The Junction Guide explains every feature, and the tour video walks through the app in about ten minutes. You can open these cards again from Help › Getting Started.",
             actions: [.tour, .guide]),
    ]
}

struct GettingStartedSheet: View {
    let onClose: () -> Void
    @State private var index = 0
    @State private var forward = true
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var scheme

    private var cards: [GettingStarted.Card] { GettingStarted.cards }
    private var card: GettingStarted.Card { cards[index] }
    private var isLast: Bool { index == cards.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                SketchArtView(art: card.art, name: card.id)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 8)
                    .id(card.id)
                    .transition(.push(from: forward ? .trailing : .leading))
            }
            .frame(height: 276)
            .frame(maxWidth: .infinity)
            .clipped()
            .background(SketchArtView.paper(scheme), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
            .padding([.horizontal, .top], 18)

            VStack(alignment: .leading, spacing: 9) {
                Text("Step \(index + 1) of \(cards.count)")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(card.title).font(.title2.weight(.semibold))
                Text(card.body).fixedSize(horizontal: false, vertical: true)
                ForEach(card.tips, id: \.self) { tip in
                    Label {
                        Text(tip).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "info.circle").foregroundStyle(SketchArtView.orange)
                    }
                    .font(.callout)
                }
                if !card.actions.isEmpty {
                    HStack(spacing: 8) { ForEach(card.actions, id: \.self) { actionButton($0) } }
                        .padding(.top, 2)
                }
            }
            .id("text-" + card.id)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 28)
            .padding(.top, 16)

            Divider()
            HStack {
                Group {
                    if index > 0 && !isLast {
                        Button("Skip") { finish() }.buttonStyle(.link).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 150, alignment: .leading)
                Spacer()
                HStack(spacing: 6) {
                    ForEach(cards.indices, id: \.self) { i in
                        Button { go(to: i) } label: {
                            Circle().fill(i == index ? SketchArtView.orange : Color.secondary.opacity(0.35))
                                .frame(width: 7, height: 7)
                                .padding(3)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Step \(i + 1): \(cards[i].title)")
                    }
                }
                Spacer()
                HStack(spacing: 8) {
                    if index > 0 { Button("Back") { go(to: index - 1) } }
                    Button(index == 0 ? "Get Started" : isLast ? "Start Printing" : "Next") {
                        isLast ? finish() : go(to: index + 1)
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(ControlButtonStyle(kind: .primary))
                    .tint(SketchArtView.orange)
                }
                .frame(width: 210, alignment: .trailing)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.bar)
        }
        .frame(width: 640, height: 600)
        .onKeyPress(.rightArrow) { if !isLast { go(to: index + 1) }; return .handled }
        .onKeyPress(.leftArrow) { if index > 0 { go(to: index - 1) }; return .handled }
        .background {
            // Esc closes the cards, like Skip.
            Button("") { finish() }.keyboardShortcut(.cancelAction).hidden()
        }
    }

    @ViewBuilder
    private func actionButton(_ action: GettingStarted.Action) -> some View {
        switch action {
        case .slicerSettings:
            SettingsLink { Text("Set Up Slicer…") }
                .simultaneousGesture(TapGesture().onEnded { SettingsTab.slicer.select() })
        case .printQueue:
            Button("Open Print Queue") { openWindow(id: "queue") }
        case .claude:
            Button("Connect to Claude…") { openWindow(id: "claude-setup") }
        case .tour:
            Button { finish(); VideoWindow.open(openWindow) } label: {
                Label("Watch the Tour", systemImage: "play.rectangle.fill")
            }
        case .guide:
            Button { finish(); GuideWindow.open(.gettingStarted, openWindow) } label: {
                Label("Open the Guide", systemImage: "book")
            }
        }
    }

    private func go(to i: Int) {
        guard i != index, cards.indices.contains(i) else { return }
        forward = i > index
        withAnimation(.easeInOut(duration: 0.3)) { index = i }
    }

    private func finish() {
        GettingStarted.markSeen()
        onClose()
    }
}

/// Help › Getting Started.
struct GettingStartedMenuButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Getting Started") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                NotificationCenter.default.post(name: .junctionShowGettingStarted, object: nil)
            }
        }
    }
}

extension Notification.Name {
    static let junctionShowGettingStarted = Notification.Name("JunctionShowGettingStarted")
}
