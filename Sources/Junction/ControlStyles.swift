import SwiftUI
import AppKit

/// Junction's look, first made for Printer Control and now used in every window: soft
/// rounded panels, outlined buttons, chips and value pills that sit with the sketches.
/// Plain SwiftUI styles, no custom drawing. `.junctionStyle()` applies the defaults to a
/// whole window.
/// Light-mode colours are chosen for WCAG AA contrast (4.5:1 or better for text).
enum ControlTheme {
    /// Bambu green in dark mode; a deeper green in light mode so white text on it and
    /// green text on a light tint stay readable (about 4.6:1).
    static let green = adaptive(dark: (0, 0xAE, 0x42), light: (0, 0x87, 0x3A))
    /// Warm orange in dark mode; a deeper amber in light mode (about 5.5:1 on white).
    static let orange = adaptive(dark: (0xF0, 0x8A, 0x24), light: (0xA6, 0x52, 0x00))
    /// Labels, units and notes: quieter than the main text but still about 6:1.
    static let muted = adaptive(dark: (0x9E, 0x9E, 0xA3), light: (0x5C, 0x5C, 0x5C))

    private static func adaptive(dark: (Int, Int, Int), light: (Int, Int, Int)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: 1)
        })
    }

    static func windowBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.11) : Color(red: 0.91, green: 0.906, blue: 0.894)
    }

    static func cardBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.145) : Color(red: 0.988, green: 0.988, blue: 0.984)
    }

    /// Fill for ordinary buttons, pills and jog buttons in light mode: a light grey that
    /// stands apart from the near-white card.
    static let lightControlFill = Color(white: 0.945)
    static let lightStroke = Color.black.opacity(0.28)

    static let buttonFont = Font.system(size: 12.5, weight: .medium, design: .rounded)

    /// Width of the grey label column every row starts with, so controls line up.
    static let labelWidth: CGFloat = 64
    static let rowSpacing: CGFloat = 6
}

// MARK: - Buttons

/// Rounded, outlined button. `.primary` is the card's main action (solid green);
/// `.warning` writes to the printer's memory (orange outline).
struct ControlButtonStyle: ButtonStyle {
    enum Kind { case normal, primary, warning }
    var kind: Kind = .normal

    func makeBody(configuration: Configuration) -> some View {
        ControlButtonBody(configuration: configuration, kind: kind)
    }
}

private struct ControlButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: ControlButtonStyle.Kind
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        configuration.label
            .labelStyle(ControlLabelStyle())
            .font(ControlTheme.buttonFont)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 11)
            .frame(minWidth: 28, minHeight: 28)
            .foregroundStyle(foreground)
            .background(shape.fill(fill))
            .overlay(shape.strokeBorder(stroke, lineWidth: 1))
            .shadow(color: .black.opacity(scheme == .light && kind != .warning ? 0.06 : 0), radius: 1, y: 1)
            .contentShape(shape)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .onHover { hovering = $0 && isEnabled }
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }

    private var foreground: Color {
        switch kind {
        case .normal: return .primary
        case .primary: return .white
        case .warning: return ControlTheme.orange
        }
    }

    private var fill: Color {
        let pressed = configuration.isPressed
        switch kind {
        case .normal:
            if scheme == .light { return pressed ? Color(white: 0.85) : hovering ? Color(white: 0.91) : ControlTheme.lightControlFill }
            return Color.primary.opacity(pressed ? 0.14 : hovering ? 0.09 : 0.05)
        case .primary: return ControlTheme.green.opacity(pressed ? 0.8 : hovering ? 0.92 : 1)
        case .warning: return ControlTheme.orange.opacity(pressed ? 0.2 : hovering ? 0.12 : 0.05)
        }
    }

    private var stroke: Color {
        switch kind {
        case .normal: return scheme == .light ? ControlTheme.lightStroke : Color.primary.opacity(0.16)
        case .primary: return ControlTheme.green
        case .warning: return ControlTheme.orange.opacity(scheme == .light ? 0.85 : 0.6)
        }
    }
}

/// Icon and title close together, icon a little smaller than the text.
private struct ControlLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 11, weight: .semibold))
            configuration.title
        }
    }
}

/// A round icon-only button (refresh).
struct ControlIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .frame(width: 28, height: 28)
            .background(Circle().fill(Color.primary.opacity(configuration.isPressed ? 0.14 : 0.05)))
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.16)))
            .contentShape(Circle())
    }
}

// MARK: - Chips

/// One chip in a chip group: a choice (`selected` shows it green) or a small action.
struct ChipButtonStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        ChipBody(configuration: configuration, selected: selected)
    }
}

private struct ChipBody: View {
    let configuration: ButtonStyleConfiguration
    let selected: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        configuration.label
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(height: 22)
            .foregroundStyle(selected ? ControlTheme.green : Color.primary.opacity(hovering ? 1 : 0.85))
            .background(shape.fill(selected ? ControlTheme.green.opacity(0.16)
                                   : Color.primary.opacity(configuration.isPressed ? 0.1 : hovering ? 0.05 : 0)))
            .overlay(shape.strokeBorder(selected ? ControlTheme.green.opacity(0.45) : .clear))
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.5)
            .onHover { hovering = $0 && isEnabled }
    }
}

extension View {
    /// The tray a row of chips sits in.
    func chipGroup() -> some View {
        HStack(spacing: 3) { self }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
    }
}

/// A row of chips that picks one value (step size, extrude amount).
struct ChipPicker<Value: Hashable>: View {
    let options: [(label: String, value: Value)]
    @Binding var selection: Value

    var body: some View {
        ForEach(options.indices, id: \.self) { i in
            let option = options[i]
            Button(option.label) { selection = option.value }
                .buttonStyle(ChipButtonStyle(selected: option.value == selection))
        }
        .chipGroup()
    }
}

// MARK: - Value pill

/// A −/+ pill around an editable number, kept within `range`.
struct ValuePill: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int
    let unit: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            stepButton("minus", -step)
            TextField("", value: $value, format: .number)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .frame(width: 34)
            Text(unit)
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(ControlTheme.muted)
                .fixedSize()
                .frame(minWidth: unit.isEmpty ? 4 : 14, alignment: .leading)
            stepButton("plus", step)
        }
        .frame(height: 28)
        .background(Capsule().fill(scheme == .light ? ControlTheme.lightControlFill : Color.primary.opacity(0.05)))
        .overlay(Capsule().strokeBorder(scheme == .light ? ControlTheme.lightStroke : Color.primary.opacity(0.16)))
        .onChange(of: value) { _, new in
            let clamped = min(max(new, range.lowerBound), range.upperBound)
            if clamped != new { value = clamped }
        }
    }

    private func stepButton(_ symbol: String, _ delta: Int) -> some View {
        Button {
            value = min(max(value + delta, range.lowerBound), range.upperBound)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .frame(width: 26, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(ControlTheme.muted)
        .disabled(delta < 0 ? value <= range.lowerBound : value >= range.upperBound)
    }
}

// MARK: - Jog pad

/// A round jog button: arrow over its axis label.
struct JogButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        JogBody(configuration: configuration)
    }
}

private struct JogBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        configuration.label
            .frame(width: 42, height: 42)
            .background(Circle().fill(configuration.isPressed ? ControlTheme.green.opacity(0.22)
                                      : hovering ? Color.primary.opacity(0.1) : scheme == .light ? ControlTheme.lightControlFill : ControlTheme.cardBackground(scheme)))
            .overlay(Circle().strokeBorder(hovering ? ControlTheme.green.opacity(0.7) : scheme == .light ? ControlTheme.lightStroke : Color.primary.opacity(0.16)))
            .contentShape(Circle())
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .onHover { hovering = $0 && isEnabled }
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Card

/// A Control card: a soft rounded panel with a green-icon title, the sketch on the left
/// and the controls on the right.
struct ControlCard<Content: View>: View {
    let title: String
    let systemImage: String
    let art: SketchArt
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text(title).font(.system(size: 14, weight: .semibold, design: .rounded))
            } icon: {
                Image(systemName: systemImage).foregroundStyle(ControlTheme.green)
            }
            HStack(alignment: .top, spacing: 16) {
                ControlCardArt(art: art, name: "control." + title)
                VStack(alignment: .leading, spacing: 10) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 16, trailing: 16))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(shape.fill(ControlTheme.cardBackground(scheme)))
        .overlay(shape.strokeBorder(Color.primary.opacity(scheme == .light ? 0.12 : 0.08)))
    }
}

/// A faded line drawing of what a Control card does, in its own column on the left of the
/// card so the controls never cover it.
struct ControlCardArt: View {
    let art: SketchArt
    let name: String
    @Environment(\.colorScheme) private var scheme

    /// The drawing column's width. The Control window's minimum width allows for it.
    static let width: CGFloat = 150

    var body: some View {
        SketchArtView(art: art, name: name, background: true)
            .frame(width: Self.width, height: Self.width * art.height / art.width)
            .opacity(scheme == .dark ? 0.34 : 0.2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The small grey label at the start of a row ("Home", "Step", "Nozzle").
struct RowLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 12, design: .rounded))
            .foregroundStyle(ControlTheme.muted)
            .frame(width: ControlTheme.labelWidth, alignment: .leading)
    }
}

/// One row of a card: the grey label column, then the controls. Rows with no label keep
/// the empty column, so every card's controls start on the same line.
struct ControlRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content
    init(_ label: String = "", @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(spacing: ControlTheme.rowSpacing) {
            RowLabel(label)
            content
        }
    }
}

/// A small note under a row, lined up with the controls.
struct ControlNote: View {
    let text: String
    var color: Color = ControlTheme.muted
    init(_ text: String, color: Color = ControlTheme.muted) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, ControlTheme.labelWidth + ControlTheme.rowSpacing)
    }
}

// MARK: - App-wide defaults

/// A GroupBox drawn as a soft rounded panel with a semibold rounded title, like the
/// Control cards.
struct PanelGroupBoxStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        PanelGroupBox(configuration: configuration)
    }
}

private struct PanelGroupBox: View {
    let configuration: GroupBoxStyleConfiguration
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            configuration.label
                .font(.system(size: 13, weight: .semibold, design: .rounded))
            configuration.content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(ControlTheme.cardBackground(scheme)))
        .overlay(shape.strokeBorder(Color.primary.opacity(scheme == .light ? 0.12 : 0.08)))
    }
}

extension View {
    /// Junction's default look for a window: outlined rounded buttons, panel group boxes,
    /// the rounded system font and green accents. Buttons that set their own style
    /// (.plain, .link, .borderless) keep it.
    func junctionStyle() -> some View {
        self
            .buttonStyle(ControlButtonStyle())
            .groupBoxStyle(PanelGroupBoxStyle())
            .fontDesign(.rounded)
            .tint(ControlTheme.green)
    }
}
