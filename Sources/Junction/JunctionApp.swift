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
        // Listen for models handed over for slicing (e.g. from the model library).
        _ = SliceSession.shared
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
                .frame(minWidth: 1100, minHeight: 680)
        }
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .help) {
                GettingStartedMenuButton()
                GuideMenuButton()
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
                QueueMenuButton()
                HistoryMenuButton()
                SliceMenuButton()
                MarketplaceMenuButton()
            }
        }

        Window("Console", id: "console") {
            ConsoleView()
                .environment(printer)
        }
        .windowResizability(.contentMinSize)

        Window("Printer Control", id: "control") {
            ControlPanelView()
                .environment(printer)
        }
        .windowResizability(.contentMinSize)

        Window("Connect to Claude", id: "claude-setup") {
            ClaudeSetupView()
        }
        .windowResizability(.contentSize)

        Window("Slice", id: "slice") {
            SliceView()
                .frame(minWidth: 900, minHeight: 600)
        }
        .windowResizability(.contentMinSize)

        Window("Print Queue", id: "queue") {
            QueueView()
                .environment(printer)
        }
        .windowResizability(.contentMinSize)

        Window("Junction Guide", id: "guide") {
            GuideView()
        }
        .windowResizability(.contentMinSize)

        Window("Print History", id: "history") {
            HistoryView()
        }
        .windowResizability(.contentMinSize)

        Window("Model Marketplace (Beta)", id: "marketplace") {
            MarketplaceView()
        }
        .windowResizability(.contentMinSize)

        Window("Junction Tour", id: "video") {
            VideoView()
        }
        .windowResizability(.contentMinSize)

        Window("Send Feedback", id: "feedback") {
            FeedbackView()
        }
        .windowResizability(.contentSize)

        Window("About Junction", id: "about") {
            AboutView()
        }
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView()
                .environment(printer)
        }

        MenuBarExtra {
            MenuBarPanel()
                .environment(printer)
        } label: {
            MenuBarLabel()
                .environment(printer)
        }
        .menuBarExtraStyle(.window)
    }
}
