import SwiftUI
import AppKit

/// The About window: the user guide, the story, release notes and future features, read from
/// Markdown files bundled into the app.
struct AboutView: View {
    enum Section: String, CaseIterable, Identifiable {
        case userGuide = "User Guide"
        case story = "The Story"
        case releaseNotes = "Release Notes"
        case future = "Future Features"

        var id: String { rawValue }

        var resource: String {
            switch self {
            case .releaseNotes: return "CHANGELOG"
            case .userGuide: return "USER-GUIDE"
            case .story: return "STORY"
            case .future: return "ROADMAP"
            }
        }
    }

    @State private var state = AboutWindow.shared

    var body: some View {
        @Bindable var state = state
        let section = state.section
        return VStack(spacing: 0) {
            header
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 14)
            Picker("Section", selection: $state.section) {
                ForEach(Section.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
            Divider()
            ScrollView {
                MarkdownView(text: AboutView.document(section.resource))
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(section)
        }
        .frame(minWidth: 640, idealWidth: 720, minHeight: 560, idealHeight: 720)
    }

    private var header: some View {
        HStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text("Junction").font(.title.weight(.semibold))
                Text(AboutView.versionText).font(.callout).foregroundStyle(.secondary)
                Text("A companion for the Ender 3 V2 3D Printer").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                WatchVideoButton()
                HStack(spacing: 6) {
                    RateButton()
                    FeedbackButton()
                }
            }
        }
    }

    static var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "dev"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "Version \(version) (build \($0))" } ?? "Version \(version)"
    }

    static func document(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "_This document is bundled into Junction.app by `make-app.sh`. It isn't available when running with `swift run`._"
        }
        return text
    }
}

/// Which About section is showing, so the Help menu can open About at the User Guide.
@MainActor
@Observable
final class AboutWindow {
    static let shared = AboutWindow()
    var section: AboutView.Section = .userGuide

    static func open(_ section: AboutView.Section, _ openWindow: OpenWindowAction) {
        shared.section = section
        openWindow(id: "about")
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Opens the About window from the app menu.
struct AboutMenuButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("About Junction") { AboutWindow.open(.userGuide, openWindow) }
    }
}

// MARK: - Markdown

/// A small block-level Markdown renderer: headings, paragraphs, bullet and numbered
/// lists, quotes, tables and rules, with inline formatting from AttributedString.
struct MarkdownView: View {
    let text: String

    enum Block {
        case heading(Int, String)
        case paragraph(String)
        case bullet(String, indent: Int)
        case numbered(String, String)
        case quote(String)
        case table([[String]])
        case rule
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(MarkdownView.parse(text).enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func view(for block: Block) -> some View {
        switch block {
        case .heading(let level, let s):
            inline(s)
                .font(level == 1 ? .title.weight(.semibold) : level == 2 ? .title3.weight(.semibold) : .headline)
                .padding(.top, level == 1 ? 4 : 8)
        case .paragraph(let s):
            inline(s).fixedSize(horizontal: false, vertical: true)
        case .bullet(let s, let indent):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•").foregroundStyle(.secondary)
                inline(s).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indent) * 16)
        case .numbered(let n, let s):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(n).foregroundStyle(.secondary).monospacedDigit()
                inline(s).fixedSize(horizontal: false, vertical: true)
            }
        case .quote(let s):
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color.accentColor).frame(width: 3)
                inline(s).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        case .table(let rows):
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            inline(cell)
                                .font(i == 0 ? .callout.weight(.semibold) : .callout)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if i == 0 { Divider() }
                }
            }
            .padding(10)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
        case .rule:
            Divider()
        }
    }

    private func inline(_ s: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return Text((try? AttributedString(markdown: s, options: options)) ?? AttributedString(s))
    }

    static func parse(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        var quote: [String] = []
        var table: [[String]] = []

        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: " "))); paragraph = [] }
            if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: " "))); quote = [] }
            if !table.isEmpty {
                // Drop empty header rows (tables that only use the header for layout).
                let rows = table.first?.allSatisfy({ $0.isEmpty }) == true ? Array(table.dropFirst()) : table
                if !rows.isEmpty { blocks.append(.table(rows)) }
                table = []
            }
        }

        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let indent = raw.prefix { $0 == " " }.count

            if line.isEmpty { flush(); continue }

            if line.hasPrefix("|") {
                if !paragraph.isEmpty || !quote.isEmpty { let t = table; table = []; flush(); table = t }
                let cells = line.trimmingCharacters(in: CharacterSet(charactersIn: "|"))
                    .components(separatedBy: "|")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                if cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) { continue } // separator row
                table.append(cells)
                continue
            }
            if !table.isEmpty { flush() }

            if line.hasPrefix("#") {
                flush()
                let level = line.prefix { $0 == "#" }.count
                blocks.append(.heading(level, line.dropFirst(level).trimmingCharacters(in: .whitespaces)))
            } else if line == "---" || line == "***" {
                flush()
                blocks.append(.rule)
            } else if line.hasPrefix("> ") || line == ">" {
                if !paragraph.isEmpty { let q = quote; quote = []; flush(); quote = q }
                quote.append(String(line.dropFirst(1)).trimmingCharacters(in: .whitespaces))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                flush()
                blocks.append(.bullet(String(line.dropFirst(2)), indent: indent / 2))
            } else if let dot = line.firstIndex(of: "."), line[..<dot].allSatisfy(\.isNumber), !line[..<dot].isEmpty,
                      line[line.index(after: dot)...].hasPrefix(" ") {
                flush()
                blocks.append(.numbered(String(line[...dot]), line[line.index(after: dot)...].trimmingCharacters(in: .whitespaces)))
            } else if indent >= 2, paragraph.isEmpty, quote.isEmpty, let last = blocks.last {
                // Continuation of a list item.
                switch last {
                case .bullet(let s, let i): blocks[blocks.count - 1] = .bullet(s + " " + line, indent: i)
                case .numbered(let n, let s): blocks[blocks.count - 1] = .numbered(n, s + " " + line)
                default: paragraph.append(line)
                }
            } else if !quote.isEmpty {
                quote.append(line)
            } else {
                paragraph.append(line)
            }
        }
        flush()
        return blocks
    }
}
