import Foundation
import UserNotifications

/// Posts macOS notifications for print events. Does nothing when run without an app
/// bundle (`swift run`), where UNUserNotificationCenter isn't available.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    private var available: Bool { Bundle.main.bundleIdentifier != nil }
    private var lastPosted: [String: Date] = [:]

    func setUp(printer: PrinterModel) {
        printer.onEvent = { [weak self, weak printer] event in
            guard let self, let printer else { return }
            self.handle(event, printer: printer)
        }
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func handle(_ event: PrinterModel.PrinterEvent, printer: PrinterModel) {
        let job = printer.file?.name ?? "The print"
        switch event {
        case .finished:
            var body = "\(job) is done."
            if let t = printer.totalPrintSeconds { body += " It took \(duration(t))." }
            post(title: "Print finished", body: body)
        case .stopped:
            post(title: "Print paused or stopped", body: "\(job) stopped before the end.")
        case .connectionLost(let reason):
            post(title: "Lost connection to the printer", body: "\(reason) during \(job). The print itself may still be running.")
        case .error(let line):
            post(title: "Printer error", body: line)
        }
    }

    /// For other parts of Junction (watch folders).
    func notify(title: String, body: String) { post(title: title, body: body) }

    private func post(title: String, body: String) {
        guard available else { return }
        // Don't repeat the same alert more than once a minute.
        let key = title + body
        if let last = lastPosted[key], Date().timeIntervalSince(last) < 60 { return }
        lastPosted[key] = Date()

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    // Show banners even when Junction is the frontmost app.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
