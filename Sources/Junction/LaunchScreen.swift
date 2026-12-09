import SwiftUI
import AppKit

/// A brief splash over the main window at launch: the icon, the name and the tagline.
/// It fades by itself after a moment, a click or any key dismisses it, and it never holds
/// up the app (everything else loads underneath).
struct LaunchScreen: View {
    let onDone: () -> Void
    @State private var shown = false

    private var version: String {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "dev"
        let b = info?["CFBundleVersion"] as? String
        return b.map { "Version \(v) (\($0))" } ?? "Version \(v)"
    }

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThickMaterial)
            RadialGradient(colors: [Color.orange.opacity(0.22), .clear],
                           center: .center, startRadius: 10, endRadius: 420)
            VStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 128, height: 128)
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
                Text("Junction")
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                Text("Simplifying 3D printing for the masses")
                    .font(.title3.italic())
                    .foregroundStyle(.secondary)
                Text(version)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 6)
            }
            .scaleEffect(shown ? 1 : 0.96)
        }
        .opacity(shown ? 1 : 0)
        .contentShape(Rectangle())
        .onTapGesture { dismiss() }
        .onAppear {
            withAnimation(.easeOut(duration: 0.25)) { shown = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { dismiss() }
        }
        .onKeyPress { _ in dismiss(); return .handled }
        .accessibilityLabel("Junction. Simplifying 3D printing for the masses")
    }

    private func dismiss() {
        guard shown else { return }
        withAnimation(.easeIn(duration: 0.35)) { shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { onDone() }
    }
}

enum LaunchScreenState {
    /// Shown once per launch, not each time the main window reopens.
    static var hasShown = false
    static var checkedWhatsNew = false
}
