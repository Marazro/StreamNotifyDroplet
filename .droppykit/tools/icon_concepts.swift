// Draws four icon concepts side by side for picking one.
//   swift .droppykit/tools/icon_concepts.swift <out.png>
import AppKit

let size: CGFloat = 512
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "concepts.png"

func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
let purpleTop = c(0.66, 0.42, 1), purpleBottom = c(0.33, 0.12, 0.78)
let liveRed = c(1, 0.23, 0.30)

func squircle(_ rect: CGRect) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
}

func background(_ rect: CGRect, _ top: NSColor, _ bottom: NSColor) {
    let path = squircle(rect)
    NSGradient(starting: top, ending: bottom)!.draw(in: path, angle: -90)
    // Soft top sheen, like the glass edge of a macOS 26 icon.
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    NSGradient(colors: [c(1, 1, 1, 0.28), c(1, 1, 1, 0)])!.draw(in: NSRect(x: rect.minX, y: rect.midY, width: rect.width, height: rect.height / 2), angle: -90)
    NSGraphicsContext.restoreGraphicsState()
}

/// A frosted-glass fill with a bright rim and an inner highlight.
func glass(_ path: NSBezierPath, tint: NSColor = .white, alpha: CGFloat = 0.9) {
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = c(0.1, 0, 0.3, 0.45)
    shadow.shadowBlurRadius = 22
    shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.set()
    tint.withAlphaComponent(alpha * 0.55).setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    let b = path.bounds
    NSGradient(colors: [tint.withAlphaComponent(alpha), tint.withAlphaComponent(alpha * 0.55)])!.draw(in: b, angle: -90)
    NSGradient(colors: [c(1, 1, 1, 0.75), c(1, 1, 1, 0)])!.draw(in: NSRect(x: b.minX, y: b.midY + b.height * 0.1, width: b.width, height: b.height * 0.4), angle: -90)
    NSGraphicsContext.restoreGraphicsState()
    c(1, 1, 1, 0.9).setStroke()
    path.lineWidth = 3
    path.stroke()
}

func dot(_ center: CGPoint, _ r: CGFloat, _ color: NSColor = liveRed) {
    let p = NSBezierPath(ovalIn: NSRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
    NSGraphicsContext.saveGraphicsState()
    let s = NSShadow(); s.shadowColor = color.withAlphaComponent(0.8); s.shadowBlurRadius = r * 0.9; s.set()
    color.setFill(); p.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.saveGraphicsState(); p.addClip()
    NSGradient(colors: [c(1, 1, 1, 0.65), c(1, 1, 1, 0)])!.draw(in: NSRect(x: center.x - r, y: center.y, width: r * 2, height: r), angle: -90)
    NSGraphicsContext.restoreGraphicsState()
}

func arc(_ center: CGPoint, _ radius: CGFloat, from: CGFloat, to: CGFloat, width: CGFloat, alpha: CGFloat) {
    let p = NSBezierPath()
    p.appendArc(withCenter: center, radius: radius, startAngle: from, endAngle: to)
    p.lineWidth = width
    p.lineCapStyle = .round
    c(1, 1, 1, alpha).setStroke()
    p.stroke()
}

func bellPath(in r: NSRect) -> NSBezierPath {
    // A bell: dome, flared skirt, flat rim.
    let p = NSBezierPath()
    let w = r.width, h = r.height, x = r.minX, y = r.minY
    p.move(to: NSPoint(x: x, y: y + h * 0.18))
    p.line(to: NSPoint(x: x + w, y: y + h * 0.18))
    p.curve(to: NSPoint(x: x + w * 0.84, y: y + h * 0.42), controlPoint1: NSPoint(x: x + w * 0.9, y: y + h * 0.26), controlPoint2: NSPoint(x: x + w * 0.84, y: y + h * 0.33))
    p.line(to: NSPoint(x: x + w * 0.84, y: y + h * 0.62))
    p.curve(to: NSPoint(x: x + w * 0.16, y: y + h * 0.62), controlPoint1: NSPoint(x: x + w * 0.84, y: y + h * 1.02), controlPoint2: NSPoint(x: x + w * 0.16, y: y + h * 1.02))
    p.line(to: NSPoint(x: x + w * 0.16, y: y + h * 0.42))
    p.curve(to: NSPoint(x: x, y: y + h * 0.18), controlPoint1: NSPoint(x: x + w * 0.16, y: y + h * 0.33), controlPoint2: NSPoint(x: x + w * 0.1, y: y + h * 0.26))
    p.close()
    p.appendOval(in: NSRect(x: x + w * 0.4, y: y, width: w * 0.2, height: h * 0.16))
    return p
}

func playTriangle(center: CGPoint, size s: CGFloat) -> NSBezierPath {
    let p = NSBezierPath()
    p.move(to: NSPoint(x: center.x - s * 0.38, y: center.y + s * 0.5))
    p.line(to: NSPoint(x: center.x + s * 0.55, y: center.y))
    p.line(to: NSPoint(x: center.x - s * 0.38, y: center.y - s * 0.5))
    p.close()
    return p
}

// MARK: Concepts

/// A: Glass bell with a glowing live dot and broadcast arcs.
func conceptBell(_ r: NSRect) {
    background(r, purpleTop, purpleBottom)
    let bell = bellPath(in: NSRect(x: r.minX + 140, y: r.minY + 120, width: 232, height: 250))
    glass(bell)
    let center = CGPoint(x: r.minX + 256, y: r.minY + 290)
    arc(center, 170, from: 20, to: 60, width: 14, alpha: 0.85)
    arc(center, 215, from: 25, to: 55, width: 12, alpha: 0.5)
    arc(center, 170, from: 120, to: 160, width: 14, alpha: 0.85)
    arc(center, 215, from: 125, to: 155, width: 12, alpha: 0.5)
    dot(CGPoint(x: r.minX + 365, y: r.minY + 360), 40)
}

/// B: A notch with a purple glow spilling out and a live pill dropping from it.
func conceptNotch(_ r: NSRect) {
    background(r, c(0.36, 0.2, 0.72), c(0.12, 0.05, 0.3))
    NSGraphicsContext.saveGraphicsState()
    squircle(r).addClip()
    let glow = NSGradient(colors: [c(0.75, 0.5, 1, 0.9), c(0.6, 0.3, 1, 0)])!
    glow.draw(fromCenter: NSPoint(x: r.midX, y: r.maxY - 120), radius: 0, toCenter: NSPoint(x: r.midX, y: r.maxY - 120), radius: 260, options: [])
    let notch = NSBezierPath(roundedRect: NSRect(x: r.midX - 150, y: r.maxY - 175, width: 300, height: 120), xRadius: 60, yRadius: 60)
    c(0.02, 0.01, 0.05).setFill(); notch.fill()
    NSGraphicsContext.restoreGraphicsState()
    let pill = NSBezierPath(roundedRect: NSRect(x: r.midX - 150, y: r.minY + 150, width: 300, height: 130), xRadius: 65, yRadius: 65)
    glass(pill)
    dot(CGPoint(x: r.midX - 80, y: r.minY + 215), 30)
    let tri = playTriangle(center: CGPoint(x: r.midX + 45, y: r.minY + 215), size: 80)
    c(0.42, 0.2, 0.9).setFill(); tri.fill()
}

/// C: A glass play button inside a notification badge with a red count dot.
func conceptPlayBadge(_ r: NSRect) {
    background(r, c(0.72, 0.45, 1), c(0.4, 0.15, 0.85))
    let card = NSBezierPath(roundedRect: NSRect(x: r.minX + 96, y: r.minY + 110, width: 320, height: 270), xRadius: 70, yRadius: 70)
    glass(card)
    let tri = playTriangle(center: CGPoint(x: r.minX + 262, y: r.minY + 245), size: 130)
    NSGraphicsContext.saveGraphicsState()
    let s = NSShadow(); s.shadowColor = c(0.3, 0.1, 0.7, 0.5); s.shadowBlurRadius = 10; s.set()
    NSGradient(starting: c(0.62, 0.38, 1), ending: c(0.42, 0.18, 0.92))!.draw(in: tri, angle: -90)
    NSGraphicsContext.restoreGraphicsState()
    dot(CGPoint(x: r.minX + 400, y: r.minY + 380), 52)
}

/// D: A glass camera-style "on air" lens: concentric rings with a live core.
func conceptOnAir(_ r: NSRect) {
    background(r, c(0.55, 0.3, 1), c(0.22, 0.06, 0.55))
    let center = CGPoint(x: r.midX, y: r.midY)
    for (radius, alpha) in [(190.0, 0.18), (150.0, 0.32), (110.0, 0.55)] as [(CGFloat, CGFloat)] {
        let ring = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        ring.lineWidth = 14
        c(1, 1, 1, alpha).setStroke()
        ring.stroke()
    }
    let disc = NSBezierPath(ovalIn: NSRect(x: center.x - 80, y: center.y - 80, width: 160, height: 160))
    glass(disc)
    dot(center, 46)
    let bell = bellPath(in: NSRect(x: r.minX + 340, y: r.minY + 330, width: 110, height: 118))
    glass(bell, tint: c(1, 0.85, 0.3), alpha: 1)
}

let concepts: [(String, (NSRect) -> Void)] = [
    ("A  Glocke + Live", conceptBell),
    ("B  Notch-Alarm", conceptNotch),
    ("C  On Air", conceptOnAir),
]

let gap: CGFloat = 60, label: CGFloat = 90
let sheet = NSSize(width: CGFloat(concepts.count) * (size + gap) + gap, height: size + gap * 2 + label)
let image = NSImage(size: sheet, flipped: false) { _ in
    c(0.11, 0.1, 0.14).setFill()
    NSRect(origin: .zero, size: sheet).fill()
    for (i, (name, draw)) in concepts.enumerated() {
        let rect = NSRect(x: gap + CGFloat(i) * (size + gap), y: gap + label, width: size, height: size)
        draw(rect)
        let text = NSAttributedString(string: name, attributes: [
            .font: NSFont.systemFont(ofSize: 40, weight: .semibold),
            .foregroundColor: NSColor.white,
        ])
        text.draw(at: NSPoint(x: rect.minX + (size - text.size().width) / 2, y: gap * 0.6))
    }
    return true
}
let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
