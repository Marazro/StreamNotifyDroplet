// Draws the icon layers for Stream Notify: a notch with a purple glow, and a
// glass "live" pill dropping out of it with a red live dot and a play mark.
// Run: swift .droppykit/tools/make_icon_layers.swift <output-folder>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let size: CGFloat = 1024

func png(_ name: String, draw: (CGContext) -> Void) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))
    draw(ctx)
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
}

// CoreGraphics' origin is bottom-left.
let notch = CGRect(x: 212, y: 690, width: 600, height: 230)
let pill = CGRect(x: 212, y: 290, width: 600, height: 270)
let dotCenter = CGPoint(x: 362, y: pill.midY)
let playCenter = CGPoint(x: 600, y: pill.midY)

// The glow the notch throws on the background, Twitch-ish purple.
png("glow.png") { ctx in
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let gradient = CGGradient(colorsSpace: space, colors: [
        CGColor(srgbRed: 0.78, green: 0.55, blue: 1, alpha: 0.95),
        CGColor(srgbRed: 0.6, green: 0.3, blue: 1, alpha: 0),
    ] as CFArray, locations: [0, 1])!
    let center = CGPoint(x: 512, y: notch.midY - 20)
    ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: 560, options: [])
}

// The notch: a black pill hanging from the top edge.
png("notch.png") { ctx in
    ctx.setFillColor(CGColor(srgbRed: 0.02, green: 0.01, blue: 0.05, alpha: 1))
    ctx.addPath(CGPath(roundedRect: notch, cornerWidth: 115, cornerHeight: 115, transform: nil))
    ctx.fillPath()
}

// The live pill the notch drops: white, drawn as glass.
png("pill.png") { ctx in
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 135, cornerHeight: 135, transform: nil))
    ctx.fillPath()
}

// The red live dot.
png("dot.png") { ctx in
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.fillEllipse(in: CGRect(x: dotCenter.x - 62, y: dotCenter.y - 62, width: 124, height: 124))
}

// The play mark, rounded at its corners.
png("play.png") { ctx in
    let s: CGFloat = 170
    let path = CGMutablePath()
    path.move(to: CGPoint(x: playCenter.x - s * 0.38, y: playCenter.y + s * 0.5))
    path.addLine(to: CGPoint(x: playCenter.x + s * 0.55, y: playCenter.y))
    path.addLine(to: CGPoint(x: playCenter.x - s * 0.38, y: playCenter.y - s * 0.5))
    path.closeSubpath()
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.setStrokeColor(NSColor.white.cgColor)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(34)
    ctx.addPath(path)
    ctx.drawPath(using: .fillStroke)
}
