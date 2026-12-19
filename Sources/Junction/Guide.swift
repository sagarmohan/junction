import SwiftUI
import AppKit

/// Built-in guidance: short cards that explain a feature the first time you meet it, and a
/// Guide window (Help → Junction Guide, or the ? buttons) that keeps every topic. The full
/// User Guide (docs/USER-GUIDE.md) is shown in About and Help → Junction User Guide.
enum GuideTopic: String, CaseIterable, Identifiable {
    case gettingStarted, printMethods, queue, simulate, history, sdCard, slicing, marketplace, claude, watchFolders, power, firmware

    /// Topics listed in the Guide. The App Store build has no Marketplace.
    static var shown: [GuideTopic] { allCases.filter { $0 != .marketplace || Marketplace.isAvailable } }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gettingStarted: return "Getting started"
        case .printMethods: return "Which way to print"
        case .queue: return "Managing the queue"
        case .simulate: return "Simulating a print"
        case .history: return "Print history and the done folder"
        case .sdCard: return "The Print Queue and the SD card"
        case .slicing: return "Slicing a model"
        case .marketplace: return "The Model Marketplace"
        case .claude: return "Connecting Claude"
        case .watchFolders: return "Watch folders"
        case .power: return "Printer power looks off"
        case .firmware: return "Updating the firmware"
        }
    }

    var systemImage: String {
        switch self {
        case .gettingStarted: return "hand.wave"
        case .printMethods: return "arrow.triangle.branch"
        case .queue: return "list.number"
        case .simulate: return "play.circle"
        case .history: return "clock.arrow.circlepath"
        case .sdCard: return "sdcard"
        case .slicing: return "square.stack.3d.up"
        case .marketplace: return "bag"
        case .claude: return "sparkles"
        case .watchFolders: return "tray.and.arrow.down"
        case .power: return "powerplug"
        case .firmware: return "cpu"
        }
    }

    /// One or two sentences for the inline card.
    var summary: String {
        switch self {
        case .gettingStarted:
            return "Connect to the printer at the bottom of the sidebar. Junction then follows whatever is printing, and the toolbar has everything else."
        case .printMethods:
            return "Putting a file on the printer's card and printing from there is the safe choice. Print over USB starts at once but needs the Mac awake and Junction running the whole time."
        case .queue:
            return "The Print Queue shows what's ready on the printer's card, what still has to go on it, and files only on the card. Drag a row by its ≡ handle to reorder, or right-click › Move Up / Move Down; right-click to print, put on the card or remove."
        case .simulate:
            return "Simulate plays the loaded G-code back at 60–1000× with no printer, so you can check layers, time and the 3D view before printing."
        case .history:
            return "Every print is kept in History. Finished queue prints move to the done folder, and Print Again puts one back in the Print Queue."
        case .sdCard:
            return "The Print Queue checks the printer's card: queued files already on it print at once, and files only on the card can be printed or deleted."
        case .slicing:
            return "Drop in an STL, 3MF or OBJ, pick a preset, and Slice turns it into G-code for the Ender and adds it to the queue."
        case .marketplace:
            return "Beta, off until you turn it on in Settings. Browse MakerWorld and Printables inside Junction. Downloaded models open in Slice, and G-code goes to the Print Queue."
        case .claude:
            return "Connect Claude so it can add G-code to your queue. Claude can never start a print; only you can."
        case .watchFolders:
            return "Any app can hand Junction a print by saving it into a watch folder. G-code joins the Print Queue, models open in Slice, and the original moves to “Added to Junction”."
        case .power:
            return "If a heater doesn't warm within 40 seconds, or the printer restarts as soon as it's asked to heat, it's probably on USB power only. Junction turns the heaters off and stops the job."
        case .firmware:
            return "Printer › Update Firmware… finds and downloads firmware for your board, puts it on an SD card in your Mac's card reader and walks you through switching the printer off and on to install it."
        }
    }

    /// The full explanation in the Guide window.
    var body: [GuideBlock] {
        switch self {
        case .gettingStarted:
            return [
                .text("Junction watches and drives the Ender 3 V2 3D Printer over its USB cable."),
                .step("Connect", "Open the connection row at the bottom of the sidebar, pick the printer's port (usbserial…) and press Connect. Turn on auto-connect in Settings so it reconnects by itself."),
                .step("Watch a print", "Start a print from the printer's screen or from Junction. Junction shows progress, layer, time left, temperatures and a 3D view. Load the same G-code (or set a sliced-files folder in Settings) so it can track layers and time."),
                .step("Print from the Mac", "Add G-code to the Print Queue, by dragging it in, slicing a model or downloading one. Put it on the printer's card, then print it from the sidebar or the Print Queue window."),
                .step("Control", "Control (⌘K) homes, moves, heats, levels and tunes. The BLTouch card sets the probe's Z offset and tests the probe. Movement is locked while a print is running."),
                .text("To see the setup cards again, with their sketches, choose Help › Getting Started."),
            ]
        case .printMethods:
            return [
                .text("There are three ways to get a print from the queue to the printer. All three ask before anything heats or moves."),
                .choice("Put on card and print", "Recommended",
                        "Junction copies the file onto the printer's SD card over USB, then starts it from the card. The copy is slow (a few KB a second, so several minutes for a big file), but once printing, the print no longer depends on the Mac: it keeps going if the Mac sleeps, restarts or the cable comes out. Use this for anything long."),
                .choice("Print over USB (streaming)", "Quick tests",
                        "Junction sends the G-code line by line while it prints. It starts straight away with no upload wait, but the Mac must stay awake and connected for the whole print: a sleep, crash or loose cable stops the print. Good for short prints and calibration pieces."),
                .choice("Copy to an SD card in the Mac", "Very big files",
                        "If the printer's card is in a reader on the Mac, Junction copies the file at full speed and ejects the card. Put it back in the printer and start it from the printer's screen. Junction still follows the print over USB."),
                .text("Put on card copies the file without starting it. It moves to Ready on the card, where Print starts it at once. Upload all to card puts every waiting file on the card while the printer is free, and Junction can put the next one on by itself after each print (Settings › Print Queue)."),
                .text("The printer can't write to its card while it's printing from it, so uploads wait until the printer is free."),
            ]
        case .queue:
            return [
                .text("The Print Queue (sidebar and ⌘J) is one list in three groups, kept in step with the printer's SD card."),
                .step("Ready on the card", "Queued files already on the printer's card. Print starts them straight away, with no copying."),
                .step("Waiting to go on the card", "Queued files not on the card yet. Put on card copies one without printing; Upload all to card copies them all, one after another. Print over USB is in the right-click menu."),
                .step("Only on the card", "Files on the card that aren't in the queue, such as ones copied on another computer. Print them, or delete them to tidy up (⌘-click or ⇧-click to pick several)."),
                .step("Add prints", "Press + or drag .gcode files in, double-click a .gcode file in Finder (or Open With › Junction), slice a model with Slice\(Marketplace.isAvailable ? ", download from the Marketplace (Beta)" : ""), or ask Claude (it can add files but never start a print)."),
                .step("Links for agents", "Any AI agent can queue a file with a link: junction://queue?file=~/Downloads/cube.gcode (add &source=Muse to mark it From Muse). Nothing prints until you press Print."),
                .step("Order", "Drag a row by its ≡ handle, or right-click › Move Up / Move Down (⌥⌘↑ / ⌥⌘↓ in the Print Queue window). The top one in each group is next."),
                .step("Next file on the card", "When a print finishes, Junction can put the next waiting file on the card while you clear the bed. Turn this on or off in the Print Queue window or Settings › Print Queue."),
                .step("Check card", "Junction reads the card when it connects and after every upload, print and delete. The refresh button reads it again."),
                .step("When it's done", "A finished queue print leaves the Print Queue, its file is deleted from the card (Settings › Printer) and its G-code moves to the done folder (Settings › Print Queue). Print History can put it back."),
            ]
        case .simulate:
            return [
                .text("Simulate needs a G-code file loaded (press Open in the toolbar, or drop one on the window) and no real print running. While the printer is printing the button reads \"Printer in use\"."),
                .step("Start", "Press Simulate for the default speed, or use its menu for 60×, 300× or 1000×. If the printer is connected Junction steps away from it and reconnects when the simulation ends."),
                .step("Watch", "The progress ring, layer, time left and 3D view behave as in a real print, using the slicer's own timing. Temperatures are made up."),
                .step("Stop", "Press Stop Simulation at any time. Nothing is ever sent to the printer."),
                .step("No file yet?", "Choose Help › Try a Sample Print to play a built-in 20 mm cube at 300×."),
            ]
        case .history:
            return [
                .text("History (⌘Y) lists every print that finished, stopped or failed while Junction was connected, with when it started, how long it took against the slicer's estimate, and the filament it used. Simulations aren't recorded."),
                .step("Print again", "Select a print and press Print Again to put its G-code back in the Print Queue. It never starts by itself."),
                .step("Done folder", "When a print from the queue finishes, its G-code moves to the done folder and leaves the Print Queue. Choose the folder, or turn this off, in Settings › Print Queue."),
                .text("A start time marked ≈ was worked out from progress, because Junction connected after the print began."),
            ]
        case .sdCard:
            return [
                .text("There's no separate SD card list any more: the Print Queue shows the card. Queued files on the card are under Ready on the card; anything else on the card is under Only on the card. System files that a Mac or PC leaves on the card are hidden."),
                .step("Print", "Right-click a file and choose Print, or select it and press Print in the Now printing card."),
                .step("Delete", "Right-click a file under Only on the card and choose Delete, or use Delete all. ⌘-click or ⇧-click to pick several first. Junction always asks, and nothing can be deleted while a print or upload is running. Delete all can also remove hidden files the Mac left on the card (tick the box)."),
                .text("Dates show when a file was put on the card, where Junction knows it: files it uploaded, or every file if the printer's firmware reports dates."),
                .step("Tidy up", "When a print that Junction started or uploaded finishes, Junction deletes that file from the card. Stopped or failed prints are kept, and prints started from the printer's own screen are never deleted. Turn this off in Settings › Printer."),
            ]
        case .slicing:
            return [
                .text(Distribution.isAppStore
                      ? "Junction doesn't include a slicer. In Settings › Slicer, pick PrusaSlicer (recommended) or OrcaSlicer, then download it from its website."
                      : "Junction doesn't include a slicer. In Settings › Slicer, pick PrusaSlicer (recommended) or OrcaSlicer and let Junction download and install it."),
                .step("Add models", "Open Slice (⇧⌘S) and drop in STL, 3MF or OBJ files\(Marketplace.isAvailable ? ", or press Open in Slice on a Marketplace download" : "")."),
                .step("Settings", "Pick a preset (Standard, Fine, Draft, Strong) and adjust layer height, walls, infill, supports, adhesion, temperatures and speed. Save your own presets."),
                .step("Slice", "Slice and add to queue puts the G-code in the Print Queue, ready to print."),
                .text("OrcaSlicer must be opened once before Junction can use it: in its setup choose Creality › Ender-3 V2, then quit it. PrusaSlicer needs no extra step."),
            ]
        case .marketplace:
            return [
                .text("The Marketplace is a Beta feature and is off at first. Turn it on in Settings › Marketplace › Show the Model Marketplace; it then appears in the sidebar and the Printer menu, marked BETA."),
                .text("The Marketplace (⇧⌘L) shows MakerWorld and Printables in Junction's own browser. Sign-ins are remembered. Junction never browses or downloads on its own; it keeps only the files you download."),
                .step("Download", "Use the site's own download button, or its Open in Bambu Studio or PrusaSlicer link. Junction unpacks zips and finds the models."),
                .step("Use it", "Open in Slice sends STL, 3MF and OBJ models to Slice. Add to Print Queue puts G-code in the queue."),
                .step("Keep track", "Star pages with ☆ to keep them under Favorites. The sidebar lists your last 30 downloads."),
            ]
        case .claude:
            return [
                .text("Claude can add G-code to the queue, list it and remove items. It can never start a print or control the printer. Open Junction › Connect to Claude…"),
                .step("1. Junction's Claude tools", "Junction checks its built-in connector works. Nothing to do."),
                .step("2. Claude Desktop", "Press Connect, then restart Claude when asked."),
                .step("3. Claude Code (optional)", "Only for people who use Claude Code in Terminal. If it isn't installed, this step shows a dash and you can skip it."),
                .step("4. Muse Code (optional)", "Only for people who use Muse Code, Meta's agent that runs in Terminal. Press Connect. For the Muse app, use a watch folder."),
                .text("Then try asking Claude: “Add ~/Downloads/cube.gcode to my Junction print queue.”"),
                .step("Muse app and other agents", "Add a watch folder in Settings › Watch Folders (for example Junction Inbox in your home folder) and ask the agent to save G-code there. New files join the Print Queue."),
            ]
        case .watchFolders:
            return [
                .text("A watch folder lets any app send Junction a file with no setup: a slicer exporting G-code, a browser download, an AI agent such as the Muse app, or a synced Dropbox or iCloud folder. Nothing prints until you press Print."),
                .step("1. Add a folder", "Settings › Watch Folders › Add Folder…, or Use Junction Inbox to make one in your home folder. Give it a label; queue items show “From” that label."),
                .step("2. Save files into it", "Point the other app's save or export folder at it. Junction waits until a file stops changing, so big or syncing files aren't read half-written."),
                .step("3. Junction takes over", "G-code (.gcode, .gco, .g) joins the Print Queue. STL, 3MF and OBJ models open in Slice. Junction keeps its own copy and moves the original into “Added to Junction” (or the Trash, if you choose)."),
                .step("If a file can't be added", "It moves into “Couldn't Add” with a note saying why, such as a sliced .gcode.3mf project that needs exporting as plain G-code."),
            ]
        case .power:
            return [
                .text("The printer's board can run on USB power alone with the power switch off. It still answers, but it can't heat."),
                .step("What Junction does", "When a heater should be warming and hasn't risen within 40 seconds, or the printer restarts within 10 seconds of being asked to heat (on USB power alone it usually does, and you may hear the probe click), Junction shows a red banner in the main and Printer Control windows and a notification, turns the heaters off and stops the job. The print is recorded as failed in History."),
                .step("What to do", "Turn the printer on and start again. The banner clears when a heater warms or when you dismiss it."),
                .text("Junction can only notice this while a heater has a target, so it can't tell whether an idle printer is on. Junction never heats the printer just to test. Switching the printer on doesn't trigger the warning."),
            ]
        case .firmware:
            return [
                .text("The Ender 3 V2 installs firmware from its SD card at power-on. Junction can't install it over USB, so it prepares the card and guides you."),
                .step("Your printer", "Junction reads the firmware version on every connect (M115, safe any time). Choose your main board, 4.2.2 or 4.2.7, printed on the board under the bed's cover."),
                .step("Get the firmware", "Professional Firmware (community): Junction checks for new releases and downloads the file for your board and probe. Creality firmware: download it from Creality's page, then choose the file."),
                .step("Copy to a card", "Use a FAT32 card in the Mac's reader. Junction copies the file to the top folder under a fresh name and moves older .bin files into an old-firmware folder."),
                .step("Install", "Disconnect, unplug the USB cable, switch the printer off, insert the card and switch it on. The screen stays dark for up to 30 seconds. Reconnect and Junction confirms the new version."),
            ]
        }
    }
}

enum GuideBlock: Hashable {
    case text(String)
    case step(String, String)
    case choice(String, String, String)
}

/// Which inline cards have been dismissed, and the master switch in Settings › Appearance.
enum Tips {
    private static func key(_ t: GuideTopic) -> String { "tip.dismissed.\(t.rawValue)" }

    static var allHidden: Bool {
        get { UserDefaults.standard.bool(forKey: "tips.allHidden") }
        set { UserDefaults.standard.set(newValue, forKey: "tips.allHidden") }
    }

    static func isDismissed(_ t: GuideTopic) -> Bool { UserDefaults.standard.bool(forKey: key(t)) }
    static func dismiss(_ t: GuideTopic) { UserDefaults.standard.set(true, forKey: key(t)) }

    static func resetAll() {
        allHidden = false
        for t in GuideTopic.allCases { UserDefaults.standard.removeObject(forKey: key(t)) }
    }
}

/// An inline tip shown until it's dismissed, with a link to the full topic.
struct TipCard: View {
    let topic: GuideTopic
    @AppStorage private var dismissed: Bool
    @AppStorage("tips.allHidden") private var allHidden = false
    @Environment(\.openWindow) private var openWindow

    init(_ topic: GuideTopic) {
        self.topic = topic
        _dismissed = AppStorage(wrappedValue: false, "tip.dismissed.\(topic.rawValue)")
    }

    var body: some View {
        if !dismissed && !allHidden {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: topic.systemImage)
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 4) {
                    Text(topic.title).font(.callout.weight(.semibold))
                    Text(topic.summary).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Learn more") { GuideWindow.open(topic, openWindow) }
                        .buttonStyle(.link)
                        .font(.callout)
                }
                Spacer(minLength: 0)
                Button {
                    withAnimation { dismissed = true }
                } label: { Image(systemName: "xmark").font(.caption.weight(.bold)) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Got it, hide this tip")
            }
            .padding(12)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor.opacity(0.25)))
        }
    }
}

/// A small ? button that opens the Guide at a topic.
struct GuideButton: View {
    let topic: GuideTopic
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button { GuideWindow.open(topic, openWindow) } label: {
            Image(systemName: "questionmark.circle")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(topic.title)
    }
}

@MainActor
@Observable
final class GuideWindow {
    static let shared = GuideWindow()
    var topic: GuideTopic? = .gettingStarted

    static func open(_ topic: GuideTopic, _ openWindow: OpenWindowAction) {
        shared.topic = topic
        openWindow(id: "guide")
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Help → Junction Guide: every topic in one place.
struct GuideView: View {
    @State private var state = GuideWindow.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var state = state
        NavigationSplitView {
            List(GuideTopic.shown, selection: $state.topic) { t in
                Label(t.title, systemImage: t.systemImage).tag(t)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Button { VideoWindow.open(openWindow) } label: {
                        Label("Watch the tour", systemImage: "play.rectangle")
                    }
                    Button { AboutWindow.open(.userGuide, openWindow) } label: {
                        Label("Full User Guide", systemImage: "book")
                    }
                    Button { openWindow(id: "feedback") } label: {
                        Label("Send feedback", systemImage: "envelope")
                    }
                }
                .buttonStyle(.link)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220)
        } detail: {
            if let t = state.topic {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Label(t.title, systemImage: t.systemImage).font(.title2.weight(.semibold))
                        ForEach(Array(t.body.enumerated()), id: \.offset) { _, block in
                            blockView(block)
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: 620, alignment: .leading)
                }
            }
        }
        .frame(minWidth: 760, minHeight: 460)
    }

    @ViewBuilder
    private func blockView(_ block: GuideBlock) -> some View {
        switch block {
        case .text(let s):
            Text(s).fixedSize(horizontal: false, vertical: true)
        case .step(let title, let s):
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(s).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        case .choice(let title, let badge, let s):
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title).font(.headline)
                    Text(badge).font(.caption.weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                }
                Text(s).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

struct GuideMenuButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Junction Guide") { GuideWindow.open(.gettingStarted, openWindow) }
            .keyboardShortcut("?", modifiers: [.command])
        Button("Junction User Guide") { AboutWindow.open(.userGuide, openWindow) }
    }
}
