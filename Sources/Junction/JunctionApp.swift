import SwiftUI
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched with `swift run` (no .app bundle) so the window
        // gets a Dock icon and keyboard focus.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        Notifier.shared.setUp(printer: PrinterModel.shared)
        PrinterModel.shared.startUp()
        // Start watching for files Claude sends, even before the Queue window is opened.
        _ = PrintQueue.shared
        // Pick up files other apps save into the watch folders (Settings › Watch Folders).
        WatchFolders.shared.start()
        // Listen for models handed over for slicing (e.g. from the model library).
        _ = SliceSession.shared
    }

    /// A USB print or an upload to the card lives in Junction: quitting ends it. Ask first.
    /// (SD card prints keep going on the printer, so they don't need asking.)
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let job = PrinterModel.shared.hostJob, job.isActive else { return .terminateNow }
        let streaming = job.mode == .stream
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = streaming ? "Quit and stop the USB print?" : "Quit and cancel the upload?"
        alert.informativeText = streaming
            ? "This print is being sent from Junction over USB, so it stops if Junction quits. Prints uploaded to the printer's SD card keep going without Junction."
            : "The file is still being copied to the printer's SD card. Quitting leaves a partial file on the card."
        alert.addButton(withTitle: "Keep Printing")
        alert.addButton(withTitle: streaming ? "Stop Print and Quit" : "Cancel Upload and Quit")
        alert.buttons.first?.keyEquivalent = "\r"
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        // Stop it the same way the Stop button does (heaters off, lift clear) or delete the
        // partial upload, then give the serial queue a moment to send that before quitting.
        PrinterModel.shared.cancelQueueJob()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// .gcode files opened with Junction and junction://queue?file=… links (OpenHandler).
    func application(_ application: NSApplication, open urls: [URL]) {
        OpenHandler.handle(urls)
    }

    // Keep watching the print from the menu bar after the window is closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct JunctionApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var printer: PrinterModel

    init() {
        // Before PrinterModel or anything else reads saved settings.
        SettingsMigration.run()
        _printer = State(initialValue: PrinterModel.shared)
    }

    var body: some Scene {
        Window("Junction", id: "main") {
            ContentView()
                .environment(printer)
                .junctionStyle()
                .frame(minWidth: 1100, minHeight: 680)
        }
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .help) {
                GettingStartedMenuButton()
                GuideMenuButton()
                SamplePrintMenuButton()
                VideoMenuButton()
                WhatsNewMenuButton()
                Divider()
                FeedbackMenuButton()
            }
            CommandGroup(replacing: .appInfo) {
                AboutMenuButton()
                ClaudeSetupMenuButton()
            }
            CommandMenu("Printer") {
                ControlMenuButton()
                OpenConsoleButton(withShortcut: true)
                FirmwareMenuButton()
                QueueMenuButton()
                HistoryMenuButton()
                SliceMenuButton()
                MarketplaceMenuButton()
            }
        }

        Window("Console", id: "console") {
            ConsoleView()
                .environment(printer)
                .junctionStyle()
        }
        .windowResizability(.contentMinSize)

        Window("Printer Control", id: "control") {
            ControlPanelView()
                .environment(printer)
        }
        .windowResizability(.contentMinSize)

        Window("Connect to Claude", id: "claude-setup") {
            ClaudeSetupView()
                .junctionStyle()
        }
        .windowResizability(.contentSize)

        Window("Slice", id: "slice") {
            SliceView()
                .junctionStyle()
                .frame(minWidth: 900, minHeight: 600)
        }
        .windowResizability(.contentMinSize)

        Window("Update Firmware", id: "firmware") {
            FirmwareUpdateView()
                .environment(printer)
                .junctionStyle()
        }
        .windowResizability(.contentMinSize)

        Window("Print Queue", id: "queue") {
            QueueView()
                .environment(printer)
                .junctionStyle()
        }
        .windowResizability(.contentMinSize)

        Window("Junction Guide", id: "guide") {
            GuideView()
                .junctionStyle()
        }
        .windowResizability(.contentMinSize)

        Window("Print History", id: "history") {
            HistoryView()
                .junctionStyle()
        }
        .windowResizability(.contentMinSize)

        Window("Model Marketplace (Beta)", id: "marketplace") {
            MarketplaceView()
                .junctionStyle()
        }
        .windowResizability(.contentMinSize)

        Window("Send Feedback", id: "feedback") {
            FeedbackView()
                .junctionStyle()
        }
        .windowResizability(.contentSize)

        Window("About Junction", id: "about") {
            AboutView()
                .junctionStyle()
        }
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView()
                .environment(printer)
                .junctionStyle()
        }

        MenuBarExtra {
            MenuBarPanel()
                .environment(printer)
                .junctionStyle()
        } label: {
            MenuBarLabel()
                .environment(printer)
        }
        .menuBarExtraStyle(.window)
    }
}
