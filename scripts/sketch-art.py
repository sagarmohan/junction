#!/usr/bin/env python3
"""Turns the line drawings in design/getting-started/*.svg (Getting Started cards) and
design/controls/*.svg (Printer Control card backgrounds) into hand-drawn sketch art for
the app and for the HTML mock.

The source SVGs are plain geometry: path/rect/circle/ellipse/line/polyline/polygon/text,
grouped with <g transform="translate() scale() rotate()">, styled by class (the "role":
ink, paper, fine, soft, dark, accent, warm, warmline, greenline, dashed) and animated by a
<g data-anim="..."> attribute. This script flattens every shape, wobbles it a little like
a pen line, and writes:

  Sources/Junction/GettingStartedArt.swift, ControlsArt.swift   (drawn by SketchArtView)
  design/<set>/out/<name>.svg      (the same sketch as SVG, used by mocks)

Run: python3 scripts/sketch-art.py
"""
import math, random, re, sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# Each art set: source folder under design/, drawing order, generated Swift file, and the
# prefix for the Swift names ("" keeps the Getting Started names as they were).
SETS = [
    ("getting-started", ["welcome", "ready", "connect", "slice", "print", "claude", "done"],
     "GettingStartedArt.swift", ""),
    ("controls", ["motion", "temperature", "tuning", "extruder", "bltouch", "mesh"],
     "ControlsArt.swift", "control"),
]
SRC = ROOT / "design" / "getting-started"
OUT = SRC / "out"
ROLES = ["ink", "paper", "fine", "soft", "dark", "accent", "warm", "warmline", "greenline", "dashed"]

# ---------- matrices ----------
def mul(a, b):
    return (a[0]*b[0]+a[2]*b[1], a[1]*b[0]+a[3]*b[1], a[0]*b[2]+a[2]*b[3],
            a[1]*b[2]+a[3]*b[3], a[0]*b[4]+a[2]*b[5]+a[4], a[1]*b[4]+a[3]*b[5]+a[5])
I = (1, 0, 0, 1, 0, 0)
def parse_transform(t):
    m = I
    for name, args in re.findall(r"(\w+)\(([^)]*)\)", t or ""):
        v = [float(x) for x in re.split(r"[ ,]+", args.strip()) if x]
        if name == "translate":
            m = mul(m, (1, 0, 0, 1, v[0], v[1] if len(v) > 1 else 0))
        elif name == "scale":
            m = mul(m, (v[0], 0, 0, v[1] if len(v) > 1 else v[0], 0, 0))
        elif name == "rotate":
            a = math.radians(v[0]); c, s = math.cos(a), math.sin(a)
            cx, cy = (v[1], v[2]) if len(v) > 2 else (0, 0)
            m = mul(m, (1, 0, 0, 1, cx, cy)); m = mul(m, (c, s, -s, c, 0, 0)); m = mul(m, (1, 0, 0, 1, -cx, -cy))
    return m
def ap(m, p):
    return (m[0]*p[0]+m[2]*p[1]+m[4], m[1]*p[0]+m[3]*p[1]+m[5])

# ---------- path parsing to polylines ----------
def cubic(p0, p1, p2, p3, n):
    out = []
    for i in range(1, n+1):
        t = i/n; u = 1-t
        out.append((u**3*p0[0]+3*u*u*t*p1[0]+3*u*t*t*p2[0]+t**3*p3[0],
                    u**3*p0[1]+3*u*u*t*p1[1]+3*u*t*t*p2[1]+t**3*p3[1]))
    return out
def dist(a, b): return math.hypot(a[0]-b[0], a[1]-b[1])

def arc_points(p0, rx, ry, phi, large, sweep, p1):
    # SVG endpoint arc to points (F.6.5)
    if rx == 0 or ry == 0: return [p1]
    phi = math.radians(phi); c, s = math.cos(phi), math.sin(phi)
    dx, dy = (p0[0]-p1[0])/2, (p0[1]-p1[1])/2
    x1, y1 = c*dx+s*dy, -s*dx+c*dy
    rx, ry = abs(rx), abs(ry)
    lam = x1*x1/(rx*rx)+y1*y1/(ry*ry)
    if lam > 1: rx *= math.sqrt(lam); ry *= math.sqrt(lam)
    num = rx*rx*ry*ry - rx*rx*y1*y1 - ry*ry*x1*x1
    den = rx*rx*y1*y1 + ry*ry*x1*x1
    co = math.sqrt(max(0, num/den)) * (-1 if large == sweep else 1)
    cxp, cyp = co*rx*y1/ry, -co*ry*x1/rx
    cx = c*cxp - s*cyp + (p0[0]+p1[0])/2
    cy = s*cxp + c*cyp + (p0[1]+p1[1])/2
    def ang(u, v):
        a = math.atan2(u[0]*v[1]-u[1]*v[0], u[0]*v[0]+u[1]*v[1]); return a
    t1 = ang((1, 0), ((x1-cxp)/rx, (y1-cyp)/ry))
    dt = ang(((x1-cxp)/rx, (y1-cyp)/ry), ((-x1-cxp)/rx, (-y1-cyp)/ry))
    if not sweep and dt > 0: dt -= 2*math.pi
    if sweep and dt < 0: dt += 2*math.pi
    n = max(4, int(abs(dt)*max(rx, ry)/7))
    out = []
    for i in range(1, n+1):
        t = t1 + dt*i/n
        x, y = rx*math.cos(t), ry*math.sin(t)
        out.append((c*x - s*y + cx, s*x + c*y + cy))
    return out

def parse_d(d):
    toks = re.findall(r"[MmLlHhVvCcSsQqAaZz]|-?(?:\d+\.?\d*|\.\d+)(?:e-?\d+)?", d)
    i = 0; cmd = None; cur = (0, 0); start = (0, 0); subs = []; pts = []; closed = False
    prev_c = None
    def num():
        nonlocal i; v = float(toks[i]); i += 1; return v
    while i < len(toks):
        if re.match(r"[A-Za-z]", toks[i]):
            cmd = toks[i]; i += 1
            if cmd in "Zz":
                if pts: subs.append((pts, True))
                pts = []; cur = start; continue
        rel = cmd.islower(); C = cmd.upper()
        ox, oy = (cur if rel else (0, 0))
        if C == "M":
            if pts: subs.append((pts, False))
            cur = (num()+ox, num()+oy); start = cur; pts = [cur]
            cmd = "l" if rel else "L"
        elif C == "L":
            cur = (num()+ox, num()+oy); pts.append(cur)
        elif C == "H":
            cur = (num()+(cur[0] if rel else 0), cur[1]); pts.append(cur)
        elif C == "V":
            cur = (cur[0], num()+(cur[1] if rel else 0)); pts.append(cur)
        elif C == "C":
            p1 = (num()+ox, num()+oy); p2 = (num()+ox, num()+oy); p3 = (num()+ox, num()+oy)
            pts += cubic(cur, p1, p2, p3, max(4, int(dist(cur, p3)/7))); prev_c = p2; cur = p3
        elif C == "S":
            p1 = (2*cur[0]-prev_c[0], 2*cur[1]-prev_c[1]) if prev_c else cur
            p2 = (num()+ox, num()+oy); p3 = (num()+ox, num()+oy)
            pts += cubic(cur, p1, p2, p3, max(4, int(dist(cur, p3)/7))); prev_c = p2; cur = p3
        elif C == "Q":
            q = (num()+ox, num()+oy); p3 = (num()+ox, num()+oy)
            p1 = (cur[0]+2/3*(q[0]-cur[0]), cur[1]+2/3*(q[1]-cur[1]))
            p2 = (p3[0]+2/3*(q[0]-p3[0]), p3[1]+2/3*(q[1]-p3[1]))
            pts += cubic(cur, p1, p2, p3, max(4, int(dist(cur, p3)/7))); cur = p3
        elif C == "A":
            rx, ry, phi, la, sw = num(), num(), num(), num(), num()
            p3 = (num()+ox, num()+oy)
            pts += arc_points(cur, rx, ry, phi, int(la), int(sw), p3); cur = p3
        if C not in "CS": prev_c = None
    if pts: subs.append((pts, False))
    return subs

def rect_d(x, y, w, h, r):
    if r <= 0: return f"M{x} {y} H{x+w} V{y+h} H{x} Z"
    r = min(r, w/2, h/2)
    return (f"M{x+r} {y} H{x+w-r} A{r} {r} 0 0 1 {x+w} {y+r} V{y+h-r} A{r} {r} 0 0 1 {x+w-r} {y+h} "
            f"H{x+r} A{r} {r} 0 0 1 {x} {y+h-r} V{y+r} A{r} {r} 0 0 1 {x+r} {y} Z")
def ellipse_d(cx, cy, rx, ry):
    return f"M{cx-rx} {cy} A{rx} {ry} 0 1 1 {cx+rx} {cy} A{rx} {ry} 0 1 1 {cx-rx} {cy} Z"

def f(el, k, d=0.0): return float(el.get(k, d))
def shape_d(el):
    tag = el.tag.split("}")[-1]
    if tag == "path": return el.get("d")
    if tag == "rect": return rect_d(f(el, "x"), f(el, "y"), f(el, "width"), f(el, "height"), f(el, "rx"))
    if tag == "circle": return ellipse_d(f(el, "cx"), f(el, "cy"), f(el, "r"), f(el, "r"))
    if tag == "ellipse": return ellipse_d(f(el, "cx"), f(el, "cy"), f(el, "rx"), f(el, "ry"))
    if tag == "line": return f"M{f(el,'x1')} {f(el,'y1')} L{f(el,'x2')} {f(el,'y2')}"
    if tag in ("polyline", "polygon"):
        nums = [float(x) for x in re.split(r"[ ,]+", el.get("points").strip())]
        d = "M" + " L".join(f"{nums[i]} {nums[i+1]}" for i in range(0, len(nums), 2))
        return d + (" Z" if tag == "polygon" else "")
    return None

# ---------- sketching ----------
def resample(pts, closed, step=13.0):
    if closed and dist(pts[0], pts[-1]) > 0.01: pts = pts + [pts[0]]
    out = [pts[0]]
    for a, b in zip(pts, pts[1:]):
        L = dist(a, b)
        n = max(1, int(L/step))
        for k in range(1, n+1):
            out.append((a[0]+(b[0]-a[0])*k/n, a[1]+(b[1]-a[1])*k/n))
    return out

def wobble(pts, closed, rng, amp, overshoot):
    pts = resample(pts, closed)
    n = len(pts)
    # smooth low-frequency noise along the normal
    phase = rng.uniform(0, 6.28); freq = rng.uniform(0.25, 0.45)
    out = []
    for i, p in enumerate(pts):
        a = pts[max(0, i-1)]; b = pts[min(n-1, i+1)]
        tx, ty = b[0]-a[0], b[1]-a[1]; L = math.hypot(tx, ty) or 1
        nx, ny = -ty/L, tx/L
        o = amp*(math.sin(i*freq+phase)*0.7 + rng.uniform(-0.3, 0.3))
        out.append((p[0]+nx*o, p[1]+ny*o))
    if closed:
        out[-1] = out[0]
    elif overshoot and n >= 2:
        for end, nb in ((0, 1), (n-1, n-2)):
            p, q = out[end], out[nb]; L = dist(p, q) or 1
            e = overshoot*rng.uniform(0.4, 1.0)
            out[end] = (p[0]+(p[0]-q[0])/L*e, p[1]+(p[1]-q[1])/L*e)
    return out

def to_d(pts, closed):
    # Catmull-Rom through the points, as cubic Béziers
    if len(pts) < 3:
        s = f"M{pts[0][0]:.1f} {pts[0][1]:.1f}" + "".join(f"L{p[0]:.1f} {p[1]:.1f}" for p in pts[1:])
        return s + ("Z" if closed else "")
    s = [f"M{pts[0][0]:.1f} {pts[0][1]:.1f}"]
    n = len(pts)
    for i in range(n-1):
        p0 = pts[i-1] if i > 0 else (pts[-2] if closed else pts[0])
        p1, p2 = pts[i], pts[i+1]
        p3 = pts[i+2] if i+2 < n else (pts[1] if closed else pts[-1])
        c1 = (p1[0]+(p2[0]-p0[0])/6, p1[1]+(p2[1]-p0[1])/6)
        c2 = (p2[0]-(p3[0]-p1[0])/6, p2[1]-(p3[1]-p1[1])/6)
        s.append(f"C{c1[0]:.1f} {c1[1]:.1f} {c2[0]:.1f} {c2[1]:.1f} {p2[0]:.1f} {p2[1]:.1f}")
    return "".join(s) + ("Z" if closed else "")

# ---------- walk ----------
def walk(svgfile, seed):
    rng = random.Random(seed)
    root = ET.parse(svgfile).getroot()
    vb = [float(x) for x in root.get("viewBox").split()]
    items = []; anims = []
    def visit(el, m, roles, anim):
        tag = el.tag.split("}")[-1]
        cls = el.get("class")
        role = cls if cls in ROLES else roles
        if tag == "g":
            m2 = mul(m, parse_transform(el.get("transform")))
            a = anim
            if el.get("data-anim"):
                anims.append(el.get("data-anim")); a = len(anims)-1
            kids = list(el)
            if el.get("data-include"):
                kids = list(ET.parse(SRC / f"{el.get('data-include')}.part.svg").getroot()) + kids
            for c in kids: visit(c, m2, role, a)
            return
        if tag == "text":
            x, y = ap(m, (f(el, "x"), f(el, "y")))
            items.append(dict(kind="text", text=(el.text or "").strip(), x=x, y=y,
                              size=f(el, "font-size", 13)*math.hypot(m[0], m[1]),
                              anchor=el.get("text-anchor", "start"), weight=el.get("font-weight", "normal"),
                              role=role or "ink", anim=anim))
            return
        d = shape_d(el)
        if not d: return
        m2 = mul(m, parse_transform(el.get("transform")))
        for pts, closed in parse_d(d):
            pts = [ap(m2, p) for p in pts]
            if len(pts) < 2: continue
            fine = role in ("fine", "dashed")
            amp = 0.45 if fine else 0.7
            a = wobble(pts, closed, rng, amp, 0 if closed else 1.6)
            b = None if role in ("dashed", "dark", "fine") else wobble(pts, closed, rng, amp*1.6, 0 if closed else 2.4)
            items.append(dict(kind="path", role=role or "ink", a=a, b=b, closed=closed, anim=anim))
    for c in root: visit(c, I, None, None)
    return vb, items, anims

# ---------- outputs ----------
STYLE = {
    "ink": dict(fill="none", stroke="var(--ink)", w=2.0),
    "paper": dict(fill="var(--paper)", stroke="var(--ink)", w=2.0),
    "fine": dict(fill="none", stroke="var(--ink)", w=1.1, o=0.75),
    "soft": dict(fill="var(--soft)", stroke="var(--ink)", w=1.8),
    "dark": dict(fill="var(--ink)", stroke="none", w=0),
    "accent": dict(fill="var(--green)", stroke="var(--ink)", w=1.8),
    "warm": dict(fill="var(--orange)", stroke="var(--ink)", w=1.8),
    "warmline": dict(fill="none", stroke="var(--orange)", w=2.6),
    "greenline": dict(fill="none", stroke="var(--green)", w=2.4),
    "dashed": dict(fill="none", stroke="var(--ink)", w=1.2, o=0.7, dash="4 4"),
}

def anim_css(i, spec):
    kind, *v = spec.split()
    if kind == "slide":
        dx, dy, per = float(v[0]), float(v[1]), float(v[2])
        return (f".a{i}{{animation:a{i} {per}s ease-in-out infinite}}"
                f"@keyframes a{i}{{0%,15%{{transform:translate({dx}px,{dy}px)}}55%,85%{{transform:translate(0,0)}}100%{{transform:translate({dx}px,{dy}px)}}}}")
    if kind == "blink":
        per = float(v[0])
        return f".a{i}{{animation:a{i} {per}s ease-in-out infinite}}@keyframes a{i}{{0%,100%{{opacity:1}}50%{{opacity:.25}}}}"
    if kind == "flow":
        per = float(v[0])
        return f".a{i} path{{animation:a{i} {per}s linear infinite}}@keyframes a{i}{{to{{stroke-dashoffset:-16}}}}"
    return ""

def write_svg(name, vb, items, anims):
    css = "".join(anim_css(i, s) for i, s in enumerate(anims))
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{" ".join(str(int(x)) for x in vb)}" class="sketch">',
           f"<style>{css}</style>"]
    open_anim = None
    for it in items:
        if it["anim"] != open_anim:
            if open_anim is not None: out.append("</g>")
            if it["anim"] is not None: out.append(f'<g class="a{it["anim"]}">')
            open_anim = it["anim"]
        if it["kind"] == "text":
            fill = "var(--orange)" if it["role"] == "warmline" else ("var(--green)" if it["role"] == "greenline" else "var(--ink)")
            out.append(f'<text x="{it["x"]:.1f}" y="{it["y"]:.1f}" font-size="{it["size"]:.1f}" text-anchor="{it["anchor"]}" '
                       f'font-weight="{it["weight"]}" fill="{fill}" class="hand">{it["text"]}</text>')
            continue
        st = STYLE[it["role"]]
        it = dict(it, a=to_d(it["a"], it["closed"]), b=it["b"] and to_d(it["b"], it["closed"]))
        dash = f' stroke-dasharray="{st["dash"]}"' if "dash" in st else ""
        op = f' stroke-opacity="{st.get("o", 1)}"'
        if st["fill"] != "none":
            out.append(f'<path d="{it["a"]}" fill="{st["fill"]}" stroke="none"/>')
        if st["stroke"] != "none":
            out.append(f'<path d="{it["a"]}" fill="none" stroke="{st["stroke"]}" stroke-width="{st["w"]}"{op}{dash} stroke-linecap="round" stroke-linejoin="round"/>')
            if it["b"]:
                out.append(f'<path d="{it["b"]}" fill="none" stroke="{st["stroke"]}" stroke-width="{st["w"]*0.45:.2f}" stroke-opacity="{st.get("o",1)*0.55:.2f}" stroke-linecap="round"/>')
    if open_anim is not None: out.append("</g>")
    out.append("</svg>")
    (OUT / f"{name}.svg").write_text("\n".join(out))

def pts_str(pts):
    # compact point list for Swift: "x y x y ..." with one decimal, smoothed there
    return " ".join(f"{p[0]:.1f} {p[1]:.1f}".replace(".0 ", " ") for p in pts)

def swift_str(s): return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'

def main():
    global SRC, OUT
    for folder, order, swift_name, prefix in SETS:
        SRC = ROOT / "design" / folder
        OUT = SRC / "out"
        build_set(folder, order, ROOT / "Sources" / "Junction" / swift_name, prefix)

def build_set(folder, order, SWIFT, prefix):
    OUT.mkdir(parents=True, exist_ok=True)
    arts = []
    for k, name in enumerate(order):
        if not (SRC / f"{name}.svg").exists(): print("missing", name); continue
        vb, items, anims = walk(SRC / f"{name}.svg", seed=k*101+7)
        write_svg(name, vb, items, anims)
        arts.append((name, vb, items, anims))
    lines = [f"// Generated by scripts/sketch-art.py from design/{folder}/*.svg. Don't edit by hand.",
             "import CoreGraphics", "", "extension SketchArt {"]
    for name, vb, items, anims in arts:
        swift_name = prefix + name[0].upper() + name[1:] if prefix else name
        lines.append(f"    static let {swift_name} = SketchArt(width: {vb[2]:g}, height: {vb[3]:g}, anims: [{', '.join(swift_str(a) for a in anims)}], items: [")
        for it in items:
            an = "nil" if it["anim"] is None else str(it["anim"])
            if it["kind"] == "text":
                lines.append(f"        .text({swift_str(it['text'])}, x: {it['x']:.1f}, y: {it['y']:.1f}, size: {it['size']:.1f}, "
                             f"anchor: .{ {'start':'leading','middle':'center','end':'trailing'}[it['anchor']] }, bold: {str(it['weight']=='bold').lower()}, role: .{it['role']}, anim: {an}),")
            else:
                b = "nil" if not it["b"] else swift_str(pts_str(it["b"]))
                lines.append(f"        .path(.{it['role']}, {swift_str(pts_str(it['a']))}, {b}, closed: {str(it['closed']).lower()}, anim: {an}),")
        lines.append("    ])")
    lines.append("}")
    SWIFT.write_text("\n".join(lines) + "\n")
    print(f"wrote {SWIFT.relative_to(ROOT)} ({SWIFT.stat().st_size//1024} KB) and {len(arts)} SVGs")

if __name__ == "__main__":
    main()
