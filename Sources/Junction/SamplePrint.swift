import SwiftUI

/// A 20 mm calibration cube, sliced with the Ender 3 V2 3D Printer profile, built into the
/// app so anyone (App Review included) can try the print view with no printer and no files.
extension PrinterModel {
    static var sampleURL: URL? { Bundle.main.url(forResource: "Sample-20mm-cube", withExtension: "gcode") }

    /// Loads the sample cube and plays it back at 300×. Never while a real print runs.
    func trySamplePrint() {
        guard let url = Self.sampleURL, !isPrintingOnPrinter else { return }
        if connection == .simulating { stopSimulation() }
        loadFile(url) { [weak self] ok in
            if ok { self?.startSimulation(speed: 300) }
        }
    }
}

/// Help › Try a Sample Print.
struct SamplePrintMenuButton: View {
    var body: some View {
        Button("Try a Sample Print") { PrinterModel.shared.trySamplePrint() }
            .disabled(PrinterModel.sampleURL == nil || PrinterModel.shared.isPrintingOnPrinter)
    }
}
