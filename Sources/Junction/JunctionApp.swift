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
    }

    // Keep watching the print from the menu bar after the window is closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct JunctionApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var printer = PrinterModel.shared

    var body: some Scene {
        Window("Junction", id: "main") {
            ContentView()
                .environment(printer)
                .frame(minWidth: 860, minHeight: 560)
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) { AboutMenuButton() }
            CommandMenu("Printer") {
                ControlMenuButton()
                OpenConsoleButton(withShortcut: true)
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

        Window("About Junction", id: "about") {
            AboutView()
        }
        .windowResizability(.contentMinSize)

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
