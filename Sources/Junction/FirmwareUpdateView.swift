import SwiftUI
import AppKit
import Combine

/// Printer › Update Firmware…: a guided firmware update. Junction reads the version over USB,
/// finds and downloads a file, copies it to an SD card in the Mac's card reader, and walks
/// through the power-cycle that makes the printer flash it. Junction itself never flashes
/// anything and never sends the file to the printer over USB.
struct FirmwareUpdateView: View {
    @Environment(PrinterModel.self) private var printer
    @State private var updater = FirmwareUpdater.shared
    @State private var source: Source = .professional
    @State private var cards: [FirmwareUpdater.CardInfo] = []
    @State private var cardURL: URL?
    @State private var eject = true
    @State private var prepared: FirmwareUpdater.PreparedCard?
    @State private var cardError: String?
    @State private var confirmCopy = false

    enum Source: String, CaseIterable, Identifiable {
        case professional = "Professional Firmware"
        case creality = "Creality firmware"
        var id: String { rawValue }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                intro
                if printer.jobActive || printer.hostJob?.isActive == true {
                    Label("A print is running. Prepare the card if you like, but don't switch the printer off until it has finished.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout)
                }
                outcomeBanner
                step(1, "Your printer", systemImage: "cpu") { printerSection }
                step(2, "Get the firmware", systemImage: "arrow.down.circle") { firmwareSection }
                step(3, "Copy it to an SD card", systemImage: "sdcard") { cardSection }
                step(4, "Install it on the printer", systemImage: "power") { flashSection }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 620, idealWidth: 680, minHeight: 560, idealHeight: 760)
        .onAppear {
            refreshCards()
            if updater.latest == nil { updater.check() }
            if printer.canControl { printer.readFirmwareVersion() }
            if updater.installed?.isProfessionalFirmware == false { source = .creality }
            if updater.installed?.isProfessionalFirmware == true { source = .professional }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in refreshCards() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in refreshCards() }
        .confirmationDialog("Copy the firmware to \(selectedCard?.name ?? "the card")?", isPresented: $confirmCopy) {
            Button("Copy to Card") { copyToCard() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Junction copies \(updater.chosenFile?.lastPathComponent ?? "the file") to the card's top folder with a new name. Any older .bin files there are moved into an \"old-firmware\" folder so the printer can't install the wrong one. Nothing is deleted.")
        }
    }

    // MARK: - Sections

    private var intro: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Update the printer's firmware").font(.title2.weight(.semibold))
            Text("The Ender 3 V2 installs new firmware from its SD card when it's switched on. Junction finds the right file, puts it on a card in your Mac's card reader and walks you through the rest. It never installs firmware over USB.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var outcomeBanner: some View {
        switch updater.outcome {
        case .updated(let from, let to):
            banner("Firmware updated. The printer now runs \(to)\(from.map { " (was \($0))" } ?? "").",
                   systemImage: "checkmark.seal.fill", tint: .green) {
                Button("Done") { updater.clearOutcome() }
            }
        case .unchanged(let name):
            banner("The printer still reports \(name), so the update didn't run. Check that the card is FAT32, the file is in its top folder, and the USB cable was unplugged while you switched the printer on. Then prepare the card again for a fresh file name.",
                   systemImage: "exclamationmark.triangle.fill", tint: .orange) {
                Button("Dismiss") { updater.forgetPendingFlash() }
            }
        case nil:
            EmptyView()
        }
    }

    private var printerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                if let fw = updater.installed {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(fw.shortName).font(.headline)
                        Text([fw.kindDescription, fw.buildDate.map { "built \($0.formatted(date: .abbreviated, time: .omitted))" }]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text(printer.canControl ? "Asking the printer…" : "Connect to the printer to read its firmware version.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Read Again") { printer.readFirmwareVersion() }
                    .disabled(!printer.canControl)
                    .help("Ask the printer which firmware it runs (M115, safe any time)")
            }
            Divider()
            HStack {
                Text("Main board")
                ChipPicker(options: MainBoard.allCases.map { ($0.rawValue, Optional($0)) },
                           selection: Binding(get: { updater.board }, set: { updater.board = $0 }))
                if updater.board == nil {
                    Text("Not chosen yet").font(.caption).foregroundStyle(ControlTheme.muted)
                }
            }
            Text("The printer can't tell Junction which board it has. Look on the board itself: with the printer unplugged, remove the cover under the bed and read the version printed next to the Creality logo (V4.2.2 or V4.2.7). Firmware for the wrong board won't run.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Toggle("A BLTouch or CR Touch probe is fitted", isOn: Binding(get: { updater.hasProbe }, set: { updater.hasProbe = $0 }))
        }
    }

    private var firmwareSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ChipPicker(options: Source.allCases.map { ($0.rawValue, $0) }, selection: $source)
            }

            switch source {
            case .professional: professionalSource
            case .creality: crealitySource
            }

            switch updater.downloadState {
            case .downloading(let done, let total):
                HStack {
                    if total > 0 {
                        ProgressView(value: Double(done), total: Double(total))
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    Button("Cancel") { updater.cancelDownload() }
                }
            case .failed(let message):
                Label(message, systemImage: "xmark.octagon").foregroundStyle(.red).font(.callout)
            case .idle:
                EmptyView()
            }

            if let file = updater.chosenFile {
                HStack {
                    Label(file.lastPathComponent, systemImage: "doc.fill")
                        .font(.callout.weight(.medium))
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                }
                .padding(8)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    private var professionalSource: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("A free, community-maintained Marlin build for the Ender 3 V2 that's updated several times a year. It replaces the printer's menus with its own and adds features. Junction checks its GitHub releases for new versions.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .firstTextBaseline) {
                switch updater.checkState {
                case .checking:
                    ProgressView().controlSize(.small)
                    Text("Looking for the latest release…").foregroundStyle(.secondary)
                case .failed(let message):
                    Label(message, systemImage: "wifi.exclamationmark").foregroundStyle(.secondary)
                case .idle:
                    if let latest = updater.latest {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Latest: \(latest.title)").font(.callout.weight(.medium))
                            availabilityText.font(.caption)
                        }
                    }
                }
                Spacer()
                Button("Check Now") { updater.check() }
                    .disabled(updater.checkState == .checking)
            }
            if updater.latest != nil {
                if updater.board == nil {
                    Text("Choose your main board above to find the right file.").font(.callout).foregroundStyle(.secondary)
                } else if let asset = updater.matchingAsset {
                    HStack {
                        Button("Download \(asset.name)") { updater.download(asset) }
                            .buttonStyle(ControlButtonStyle(kind: .primary))
                            .disabled(updater.isDownloading)
                        Spacer()
                    }
                    if asset.name.lowercased().contains("ubl") {
                        Label("This build uses Unified Bed Leveling (UBL). On UBL, the G29 in Junction's start G-code doesn't probe a fresh mesh, so make and save a mesh once from the printer's menu; prints then load it.",
                              systemImage: "info.circle")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    HStack {
                        Text("This release has no ready-made file for a \(updater.board?.rawValue ?? "") board \(updater.hasProbe ? "with" : "without") a probe.")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Link("Open the release", destination: updater.latest?.page ?? FirmwareUpdater.professionalPage)
                    }
                }
            }
            credits
            Toggle("Check for new firmware once a day", isOn: Binding(get: { updater.checkAutomatically },
                                                                     set: { updater.checkAutomatically = $0 }))
                .font(.callout)
        }
    }

    /// Credit to the people who make Professional Firmware, with links to their project.
    private var credits: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Professional Firmware is made by mriscoc and its community of contributors, building on Marlin. Junction only downloads their releases; thank them, ask questions and report problems on their project.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                Link("Website", destination: FirmwareUpdater.professionalPage)
                Link("Wiki", destination: FirmwareUpdater.professionalWiki)
                Link("Forum", destination: FirmwareUpdater.professionalForum)
                Link("Reddit", destination: FirmwareUpdater.professionalReddit)
                Link("Release notes", destination: updater.latest?.page ?? FirmwareUpdater.professionalReleases)
            }
            .font(.caption)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder private var availabilityText: some View {
        switch updater.availability {
        case .update: Text("Newer than the firmware on your printer.").foregroundStyle(.green)
        case .upToDate: Text("Your printer already runs this version or newer.").foregroundStyle(.secondary)
        case .alternative: Text("Your printer runs other firmware. Switching is optional.").foregroundStyle(.secondary)
        case .unknown: Text(updater.installed == nil ? "Connect to compare it with your printer's firmware." : "Junction couldn't tell which is newer.")
            .foregroundStyle(.secondary)
        }
    }

    private var crealitySource: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Creality's own firmware is what the printer came with. Creality publishes it on its website rather than in a feed Junction can check, so download it there: pick the file for your board and for BLTouch if you have one. Then choose the downloaded .bin, or the .zip it came in.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Open Creality's Download Page") { NSWorkspace.shared.open(FirmwareUpdater.crealityPage) }
                Button("Choose Downloaded File…") { updater.chooseFile() }
            }
        }
    }

    private var selectedCard: FirmwareUpdater.CardInfo? {
        cards.first { $0.url == cardURL } ?? cards.first
    }

    private var cardSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if cards.isEmpty {
                HStack {
                    Text("Put the printer's SD card (or any small card) in your Mac's card reader.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Look Again") { refreshCards() }
                }
            } else {
                Picker("Card", selection: Binding(get: { selectedCard?.url }, set: { cardURL = $0 })) {
                    ForEach(cards, id: \.url) { card in
                        Text("\(card.name) (\(card.format)\(card.capacity.map { ", " + ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? ""))")
                            .tag(Optional(card.url))
                    }
                }
                if let card = selectedCard {
                    if card.isExFAT || !card.isFAT32 {
                        Label("The printer can only read FAT32 cards. Erase this card in Disk Utility as MS-DOS (FAT) first; that deletes everything on it.",
                              systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange).font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let capacity = card.capacity, capacity > 34_000_000_000 {
                        Label("Cards over 32 GB often don't work in the Ender. An 8 GB or smaller card is the safest choice.",
                              systemImage: "info.circle")
                            .foregroundStyle(.secondary).font(.caption)
                    }
                }
                Toggle("Eject the card when done", isOn: $eject)
                HStack {
                    Button("Copy Firmware to Card…") { confirmCopy = true }
                        .buttonStyle(ControlButtonStyle(kind: .primary))
                        .disabled(updater.chosenFile == nil || selectedCard == nil)
                    if updater.chosenFile == nil {
                        Text("Get the firmware first (step 2).").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let prepared {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Copied to \(prepared.cardName) as \(prepared.fileName).", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    if !prepared.movedAside.isEmpty {
                        Text("Moved \(prepared.movedAside.joined(separator: ", ")) into the card's old-firmware folder.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text(prepared.ejected ? "The card is ejected. Take it out of the reader." : "Eject the card before taking it out.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let cardError {
                Label(cardError, systemImage: "xmark.octagon").foregroundStyle(.red).font(.callout)
            }
        }
    }

    private var flashSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            numbered(1, "Wait until nothing is printing.")
            HStack {
                numbered(2, "Disconnect Junction and unplug the USB cable from the printer. The board stays powered over USB otherwise, and then it doesn't restart.")
                Spacer()
                if printer.isConnectedOrTrying {
                    Button("Disconnect") { printer.disconnect() }
                        .disabled(printer.jobActive || printer.hostJob?.isActive == true)
                }
            }
            numbered(3, "Switch the printer off and put the card in it.")
            numbered(4, "Switch the printer on. The screen stays dark for 10 to 30 seconds while it installs the firmware. Don't switch it off during this time.")
            numbered(5, "When the printer's normal screen appears, plug the USB cable back in and connect. Junction reads the new version and tells you here whether the update worked.")
            numbered(6, "Afterwards, restore the default settings from the printer's menu (or Initialize EEPROM), then set the BLTouch Z offset again in Printer Control and level the bed.")
            Text("If the screen stays dark, the board didn't take the file. Prepare the card again (Junction gives the file a new name each time; the printer skips a name it has installed before) and try once more. A wrong file doesn't damage the board: it can always take another file from the card, so flashing the right one fixes it.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let pending = updater.pendingFlash {
                Text("Waiting to confirm: \(pending.fileName) was put on a card \(pending.preparedAt.formatted(.relative(presentation: .named))).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Link("Professional Firmware install guide", destination: FirmwareUpdater.professionalInstallGuide)
                .font(.caption)
        }
    }

    // MARK: - Helpers

    private func refreshCards() {
        cards = FirmwareUpdater.cards()
        if let cardURL, !cards.contains(where: { $0.url == cardURL }) { self.cardURL = nil }
    }

    private func copyToCard() {
        guard let card = selectedCard else { return }
        cardError = nil
        do {
            prepared = try updater.prepare(card: card, eject: eject)
            refreshCards()
        } catch {
            cardError = error.localizedDescription
        }
    }

    private func step<Content: View>(_ number: Int, _ title: String, systemImage: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        GroupBox {
            content()
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label("\(number). \(title)", systemImage: systemImage).font(.headline)
        }
    }

    private func numbered(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(n).").monospacedDigit().foregroundStyle(.secondary)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func banner<Actions: View>(_ text: String, systemImage: String, tint: Color,
                                       @ViewBuilder actions: () -> Actions) -> some View {
        HStack(alignment: .top) {
            Image(systemName: systemImage).foregroundStyle(tint)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer()
            actions()
        }
        .padding(10)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Printer › Update Firmware…
struct FirmwareMenuButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(FirmwareUpdater.shared.updateAvailable ? "Update Firmware… (new version)" : "Update Firmware…") {
            openWindow(id: "firmware")
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}
