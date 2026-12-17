import SwiftUI
import AppKit

/// Hand-drawn line art for the Getting Started cards. The drawings live as plain SVG in
/// `design/getting-started/`; `scripts/sketch-art.py` wobbles every line like a pen stroke
/// and writes the points into `GettingStartedArt.swift`. Each line is drawn twice (a firm
/// pass and a faint second pass), which gives the sketched look.
struct SketchArt {
    enum Role {
        case ink, paper, fine, soft, dark, accent, warm, warmline, greenline, dashed
    }

    enum Anchor { case leading, center, trailing }

    enum Item {
        /// Points "x y x y …" smoothed into curves; `b` is the faint second pass.
        case path(Role, String, String?, closed: Bool, anim: Int?)
        case text(String, x: CGFloat, y: CGFloat, size: CGFloat, anchor: Anchor, bold: Bool, role: Role, anim: Int?)
    }

    let width: CGFloat
    let height: CGFloat
    /// "slide dx dy seconds" or "blink seconds", indexed by an item's `anim`.
    let anims: [String]
    let items: [Item]
}

// MARK: - Parsing (once per drawing)

private struct SketchStroke {
    let role: SketchArt.Role
    let main: Path
    let second: Path?
    let anim: Int?
}

private enum SketchGeometry {
    static func points(_ s: String) -> [CGPoint] {
        let nums = s.split(separator: " ").compactMap { Double($0) }
        return stride(from: 0, to: nums.count - 1, by: 2).map { CGPoint(x: nums[$0], y: nums[$0 + 1]) }
    }

    /// Catmull-Rom through the points, as cubic curves (the same curve the SVG mock uses).
    static func path(_ s: String, closed: Bool) -> Path {
        let p = points(s)
        var path = Path()
        guard let first = p.first else { return path }
        path.move(to: first)
        let n = p.count
        guard n >= 3 else {
            p.dropFirst().forEach { path.addLine(to: $0) }
            if closed { path.closeSubpath() }
            return path
        }
        for i in 0..<(n - 1) {
            let p0 = i > 0 ? p[i - 1] : (closed ? p[n - 2] : p[0])
            let p1 = p[i], p2 = p[i + 1]
            let p3 = i + 2 < n ? p[i + 2] : (closed ? p[1] : p[n - 1])
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        if closed { path.closeSubpath() }
        return path
    }
}

/// Parsed paths, built the first time each drawing shows. Only touched while drawing on
/// the main thread.
private final class SketchCache {
    static let shared = SketchCache()
    private var strokes: [String: [SketchStroke?]] = [:]

    /// One entry per item (nil for text), keyed by the drawing's size and item count.
    func strokes(for art: SketchArt, key: String) -> [SketchStroke?] {
        if let s = strokes[key] { return s }
        let s: [SketchStroke?] = art.items.map { item in
            guard case let .path(role, a, b, closed, anim) = item else { return nil }
            return SketchStroke(role: role, main: SketchGeometry.path(a, closed: closed),
                                second: b.map { SketchGeometry.path($0, closed: closed) }, anim: anim)
        }
        strokes[key] = s
        return s
    }
}

// MARK: - Drawing

struct SketchArtView: View {
    let art: SketchArt
    /// Names the drawing in the path cache.
    let name: String
    /// Faded line art behind other content: paper fills cut the lines behind them instead
    /// of painting a panel, and text is left out.
    var background = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let green = Color(red: 0, green: 0xAE / 255.0, blue: 0x42 / 255.0)   // Bambu green
    static let orange = Color(red: 0xF0 / 255.0, green: 0x8A / 255.0, blue: 0x24 / 255.0)

    /// The illustration panel's paper colour (warm white, or a dark warm grey).
    static func paper(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.17, green: 0.165, blue: 0.155) : Color(red: 1, green: 0.992, blue: 0.973)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || art.anims.isEmpty)) { context in
            Canvas { ctx, size in
                draw(&ctx, size: size, time: reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate)
            }
        }
        .accessibilityHidden(true)
    }

    private func draw(_ ctx: inout GraphicsContext, size: CGSize, time: Double) {
        let scale = min(size.width / art.width, size.height / art.height)
        ctx.translateBy(x: (size.width - art.width * scale) / 2, y: (size.height - art.height * scale) / 2)
        ctx.scaleBy(x: scale, y: scale)

        let ink: Color = scheme == .dark ? Color(white: 0.9) : Color(white: 0.165)
        let paper = Self.paper(scheme)
        let strokes = SketchCache.shared.strokes(for: art, key: name)
        let round = StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round)

        for (i, item) in art.items.enumerated() {
            var c = ctx
            switch item {
            case let .text(text, x, y, size, anchor, bold, role, anim):
                if background { continue }
                apply(anim, to: &c, time: time)
                let color: Color = role == .warmline ? Self.orange : role == .greenline ? Self.green : ink
                let t = Text(text).font(.system(size: size, weight: bold ? .semibold : .regular, design: .rounded))
                    .foregroundColor(color)
                let ax: CGFloat = anchor == .leading ? 0 : anchor == .center ? 0.5 : 1
                c.draw(t, at: CGPoint(x: x, y: y), anchor: UnitPoint(x: ax, y: 0.78))
            case .path:
                guard let s = strokes[i] else { continue }
                apply(s.anim, to: &c, time: time)
                let (fill, stroke, width, opacity, dash) = style(s.role, ink: ink, paper: paper)
                if let fill {
                    if background && s.role == .paper {
                        var cut = c
                        cut.blendMode = .destinationOut
                        cut.fill(s.main, with: .color(.black))
                    } else {
                        c.fill(s.main, with: .color(fill))
                    }
                }
                guard let stroke else { continue }
                var st = round
                st.lineWidth = width
                st.dash = dash
                c.stroke(s.main, with: .color(stroke.opacity(opacity)), style: st)
                if let second = s.second {
                    var st2 = round
                    st2.lineWidth = width * 0.45
                    c.stroke(second, with: .color(stroke.opacity(opacity * 0.55)), style: st2)
                }
            }
        }
    }

    private func style(_ role: SketchArt.Role, ink: Color, paper: Color)
        -> (fill: Color?, stroke: Color?, width: CGFloat, opacity: Double, dash: [CGFloat]) {
        switch role {
        case .ink: return (nil, ink, 2, 1, [])
        case .paper: return (paper, ink, 2, 1, [])
        case .fine: return (nil, ink, 1.1, 0.75, [])
        case .soft: return (ink.opacity(0.08), ink, 1.8, 1, [])
        case .dark: return (ink, nil, 0, 1, [])
        case .accent: return (Self.green, ink, 1.8, 1, [])
        case .warm: return (Self.orange, ink, 1.8, 1, [])
        case .warmline: return (nil, Self.orange, 2.6, 1, [])
        case .greenline: return (nil, Self.green, 2.4, 1, [])
        case .dashed: return (nil, ink, 1.2, 0.7, [4, 4])
        }
    }

    /// Moves or fades an animated group. "slide": rests at (dx, dy), eases to its drawn
    /// place, holds, and eases back. "blink": fades to a quarter and back.
    private func apply(_ anim: Int?, to c: inout GraphicsContext, time: Double) {
        guard let anim, anim < art.anims.count else { return }
        let parts = art.anims[anim].split(separator: " ")
        let v = parts.dropFirst().compactMap { Double($0) }
        switch parts.first {
        case "slide" where v.count == 3:
            guard time > 0 else { return }
            let f = (time / v[2]).truncatingRemainder(dividingBy: 1)
            let k: Double   // 1 = at the offset, 0 = in place
            switch f {
            case ..<0.15: k = 1
            case ..<0.55: k = 1 - ease((f - 0.15) / 0.4)
            case ..<0.85: k = 0
            default: k = ease((f - 0.85) / 0.15)
            }
            c.translateBy(x: v[0] * k, y: v[1] * k)
        case "blink" where v.count == 1:
            guard time > 0 else { return }
            let f = (time / v[0]).truncatingRemainder(dividingBy: 1)
            c.opacity = 1 - 0.75 * (0.5 - 0.5 * cos(f * 2 * .pi))
        default:
            break
        }
    }

    private func ease(_ t: Double) -> Double { t * t * (3 - 2 * t) }
}
