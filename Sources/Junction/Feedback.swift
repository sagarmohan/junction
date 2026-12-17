import SwiftUI
import AppKit

/// Send Feedback: a short form that opens a pre-filled email in the user's mail app.
/// Nothing is sent by Junction itself, so it works in the App Sandbox and collects no data
/// on its own. App details are on by default; the printer log is opt-in and previewed.
enum Feedback {
    /// Where feedback goes (also the App Store support contact).
    static let address = "junction@sagarmohan.com"

    enum Kind: String, CaseIterable, Identifiable {
        case bug = "Something's wrong"
        case idea = "An idea"
        case question = "A question"
        var id: String { rawValue }
        var subject: String {
            switch self {
            case .bug: return "Bug report"
            case .idea: return "Idea"
            case .question: return "Question"
            }
        }
    }

    /// App, macOS and Mac model. No names, serial numbers or paths.
    static var appDetails: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return """
            Junction \(AboutView.versionText.replacingOccurrences(of: "Version ", with: ""))
            macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)
            Mac model: \(macModel)
            """
    }

    static var macModel: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "unknown" }
        var chars = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &chars, &size, nil, 0)
        return String(cString: chars)
    }

    /// The last lines of the printer console, with the user's home folder hidden.
    @MainActor
    static func recentLog(lines: Int = 200) -> String {
        let home = NSHomeDirectory()
        return PrinterModel.shared.consoleLines.suffix(lines)
            .map { $0.replacingOccurrences(of: home, with: "~") }
            .joined(separator: "\n")
    }
}

/// The Send Feedback window.
struct FeedbackView: View {
    @State private var kind: Feedback.Kind = .bug
    @State private var message = ""
    @State private var includeDetails = true
    @State private var includeLog = false
    @State private var showLog = false
    @State private var status: String?
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Send Feedback").font(.title2.weight(.semibold))
            Text("Tell us what went wrong, what you'd like, or what's unclear. This opens an email in your mail app, so you can read it before you send it.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                Text("About").foregroundStyle(ControlTheme.muted)
                ChipPicker(options: Feedback.Kind.allCases.map { ($0.rawValue, $0) }, selection: $kind)
            }

            TextEditor(text: $message)
                .font(.body)
                .frame(minHeight: 140)
                .overlay(alignment: .topLeading) {
                    if message.isEmpty {
                        Text(placeholder).foregroundStyle(.tertiary).padding(.leading, 5).allowsHitTesting(false)
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))

            Toggle(isOn: $includeDetails) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Include app and Mac version")
                    Text(Feedback.appDetails.replacingOccurrences(of: "\n", with: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Toggle("Include the recent printer log", isOn: $includeLog)
                Button(showLog ? "Hide" : "Preview") { showLog.toggle() }
                    .buttonStyle(.link)
            }
            if showLog {
                ScrollView {
                    Text(logText.isEmpty ? "The log is empty." : logText)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                }
                .frame(height: 120)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
            }
            Text("The log is the printer's replies from the Console: temperatures, progress and file names on the SD card. It helps with connection and printing problems.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                if let status { Text(status).font(.callout).foregroundStyle(.secondary) }
                Spacer()
                Button("Copy") { copy() }
                    .help("Copy the message, to paste wherever you like")
                Button("Open in Mail") { send() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    private var placeholder: String {
        switch kind {
        case .bug: return "What happened, and what did you expect?"
        case .idea: return "What would make Junction better for you?"
        case .question: return "What would you like to know?"
        }
    }

    private var logText: String { Feedback.recentLog() }

    private var subject: String { "Junction feedback: \(kind.subject)" }

    private var bodyText: String {
        var text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if includeDetails { text += "\n\n--\n" + Feedback.appDetails }
        if includeLog, !logText.isEmpty { text += "\n\nRecent printer log:\n" + logText }
        return text
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("To: \(Feedback.address)\nSubject: \(subject)\n\n\(bodyText)", forType: .string)
        status = "Copied. Send it to \(Feedback.address)."
    }

    private func send() {
        if let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: [bodyText]) {
            service.recipients = [Feedback.address]
            service.subject = subject
            service.perform(withItems: [bodyText])
            dismissWindow(id: "feedback")
            return
        }
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = Feedback.address
        components.queryItems = [URLQueryItem(name: "subject", value: subject),
                                 URLQueryItem(name: "body", value: bodyText)]
        if let url = components.url, NSWorkspace.shared.open(url) {
            dismissWindow(id: "feedback")
        } else {
            copy()
            status = "No mail app found. Copied instead: send it to \(Feedback.address)."
        }
    }
}

/// Help › Send Feedback…
struct FeedbackMenuButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Send Feedback…") {
            openWindow(id: "feedback")
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

/// A labelled button for About.
struct FeedbackButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button {
            openWindow(id: "feedback")
            NSApp.activate(ignoringOtherApps: true)
        } label: {
            Label("Send feedback", systemImage: "envelope")
        }
    }
}
