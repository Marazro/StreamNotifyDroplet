// Draws the icon layers for Stream Notify: a little retro TV with bunny-ear
// antennas, a live dot on its screen and a spark on one antenna tip.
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
let body = CGRect(x: 182, y: 250, width: 660, height: 470)
let screen = body.insetBy(dx: 58, dy: 58)
let leftTip = CGPoint(x: 330, y: 930)
let rightTip = CGPoint(x: 728, y: 900)
let antennaBase = CGPoint(x: 512, y: body.maxY + 6)

// The TV: a thick rounded frame, two antennas, a ball tip, two stubby feet.
png("tv.png") { ctx in
    ctx.setFillColor(NSColor.white.cgColor)
    let frame = CGMutablePath()
    frame.addRoundedRect(in: body, cornerWidth: 150, cornerHeight: 150)
    frame.addRoundedRect(in: screen, cornerWidth: 96, cornerHeight: 96)
    ctx.addPath(frame)
    ctx.fillPath(using: .evenOdd)

    ctx.setStrokeColor(NSColor.white.cgColor)
    ctx.setLineCap(.round)
    ctx.setLineWidth(42)
    for tip in [leftTip, rightTip] {
        ctx.move(to: antennaBase)
        ctx.addLine(to: tip)
        ctx.strokePath()
    }
    ctx.fillEllipse(in: CGRect(x: leftTip.x - 44, y: leftTip.y - 44, width: 88, height: 88))
    // A knob where the antennas meet.
    ctx.fillEllipse(in: CGRect(x: antennaBase.x - 52, y: antennaBase.y - 30, width: 104, height: 70))

    ctx.setLineWidth(46)
    ctx.move(to: CGPoint(x: 330, y: body.minY + 4)); ctx.addLine(to: CGPoint(x: 290, y: 150)); ctx.strokePath()
    ctx.move(to: CGPoint(x: 694, y: body.minY + 4)); ctx.addLine(to: CGPoint(x: 734, y: 150)); ctx.strokePath()
}

// The live dot, in the middle of the screen.
png("live.png") { ctx in
    ctx.setFillColor(NSColor.white.cgColor)
    let r: CGFloat = 92
    ctx.fillEllipse(in: CGRect(x: screen.midX - r, y: screen.midY - r, width: 2 * r, height: 2 * r))
}

// A four-point spark sitting on the right antenna's tip.
png("spark.png") { ctx in
    ctx.setFillColor(NSColor.white.cgColor)
    let c = rightTip, outer: CGFloat = 112, inner: CGFloat = 30
    let path = CGMutablePath()
    for i in 0..<8 {
        let angle = CGFloat(i) * .pi / 4 + .pi / 2
        let radius = i.isMultiple(of: 2) ? outer : inner
        let p = CGPoint(x: c.x + cos(angle) * radius, y: c.y + sin(angle) * radius)
        if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
    }
    path.closeSubpath()
    ctx.addPath(path)
    ctx.fillPath()
}
