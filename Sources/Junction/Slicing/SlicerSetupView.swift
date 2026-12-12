import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Settings › Slicer: pick PrusaSlicer or OrcaSlicer, install it, test it. Three steps.
struct SlicerSetupSection: View {
    @State private var integration = SlicerIntegration.shared
    @State private var installer = SlicerInstaller.shared

    var body: some View {
        Section {
            step(1, done: true, title: "Choose a slicer") {
                Picker("Slicer", selection: Binding(get: { integration.kind }, set: { integration.kind = $0 })) {
                    ForEach(SlicerKind.allCases) { kind in
                        Text(kind == .prusa ? "\(kind.name) (recommended)" : kind.name).tag(kind)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                .disabled(installer.isBusy)
                Text(integration.kind.blurb).font(.caption).foregroundStyle(.secondary)
            }

            step(2, done: integration.isReady && !integration.needsFirstLaunch, title: integration.isReady ? "\(integration.label) is installed" : "Install \(integration.kind.name)") {
                installStep
            }

            step(3, done: isTestPassed, title: "Test it") {
                testStep
            }
        } header: {
            Text("Slicer")
        } footer: {
            Text("PrusaSlicer and OrcaSlicer are free, open-source apps (AGPL-3.0) made by others. Junction doesn't include either one. It runs the copy you install to turn models into G-code.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { integration.refresh() }
        // Coming back from OrcaSlicer's setup: look for its profiles again.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            integration.refresh()
        }
    }

    private var isTestPassed: Bool {
        if case .passed = integration.test { return true }
        return false
    }

    @ViewBuilder
    private var installStep: some View {
        switch installer.state {
        case .finding:
            HStack { ProgressView().controlSize(.small); Text("Finding the latest release…") }
        case .downloading(let version, let done, let total):
            VStack(alignment: .leading, spacing: 4) {
                Text("Downloading \(integration.kind.name) \(version)…")
                if total > 0 {
                    ProgressView(value: Double(done), total: Double(total))
                    Text("\(ByteCountFormatter.string(fromByteCount: done, countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
                Button("Cancel") { installer.cancel() }
            }
        case .installing(let version):
            HStack { ProgressView().controlSize(.small); Text("Checking and installing \(integration.kind.name) \(version)…") }
        default:
            VStack(alignment: .leading, spacing: 6) {
                if let app = integration.appURL {
                    Text(app.path(percentEncoded: false)).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                } else {
                    Text(Distribution.isAppStore
                         ? "Download \(integration.kind.name) from its website and install it, then press Check again."
                         : "Junction downloads the official release from GitHub, checks its signature and copies it to Applications.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if integration.needsFirstLaunch {
                    Label(integration.orcaProfiles == .neverOpened
                          ? "One more step: open OrcaSlicer once so it can set up its printer profiles. In its setup, choose Creality › Ender-3 V2, then quit it."
                          : "OrcaSlicer doesn't have the Creality Ender-3 V2 profile yet. Open it, add Creality › Ender-3 V2 (Printer › Add printer), then quit it.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Open OrcaSlicer") { integration.openSlicerApp() }
                        Button("Check again") { integration.refresh() }
                    }
                }
                if case .failed(let message) = installer.state {
                    Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.red).font(.caption)
                }
                HStack {
                    if Distribution.isAppStore {
                        Button("Get \(integration.kind.name)…") { NSWorkspace.shared.open(integration.kind.downloadPage) }
                        if !integration.isReady {
                            Button("Check again") { integration.refresh() }
                        }
                    } else {
                        Button(integration.isReady ? "Download the latest" : "Download and install") {
                            installer.install(integration.kind)
                        }
                    }
                    Button("Use one I already have…") { chooseApp() }
                }
            }
        }
    }

    @ViewBuilder
    private var testStep: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Slices a 20 mm cube with the Ender 3 V2 3D Printer profile. Nothing is sent to the printer.")
                .font(.caption).foregroundStyle(.secondary)
            switch integration.test {
            case .running:
                HStack { ProgressView().controlSize(.small); Text("Slicing…") }
            case .passed(let message):
                Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed(let message):
                Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            case .notRun:
                EmptyView()
            }
            Button("Slice a test cube") { Task { await integration.runTest() } }
                .disabled(!integration.isReady || integration.needsFirstLaunch || integration.test == .running || installer.isBusy)
        }
    }

    private func step<Content: View>(_ n: Int, done: Bool, title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle().fill(done ? Color.green : Color.accentColor).frame(width: 22, height: 22)
                if done {
                    Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white)
                } else {
                    Text("\(n)").font(.caption.bold()).foregroundStyle(.white)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(title).fontWeight(.semibold)
                content()
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Use This Slicer"
        panel.message = "Choose \(integration.kind.name).app"
        if panel.runModal() == .OK, let url = panel.url {
            integration.useApp(url)
        }
    }
}
