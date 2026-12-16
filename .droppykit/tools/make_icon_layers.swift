// Draws the icon layers for Stream Notify (broadcast waves + live dot).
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

let c = CGPoint(x: size / 2, y: size / 2)

// Waves: two arcs on each side of the centre, round caps.
png("waves.png") { ctx in
    ctx.setStrokeColor(NSColor.white.cgColor)
    ctx.setLineCap(.round)
    for (radius, width) in [(CGFloat(230), CGFloat(62)), (CGFloat(370), CGFloat(62))] {
        ctx.setLineWidth(width)
        let span = CGFloat.pi / 3.2
        ctx.addArc(center: c, radius: radius, startAngle: -span, endAngle: span, clockwise: false)
        ctx.strokePath()
        ctx.addArc(center: c, radius: radius, startAngle: .pi - span, endAngle: .pi + span, clockwise: false)
        ctx.strokePath()
    }
}

// The live dot in the middle.
png("live-dot.png") { ctx in
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.fillEllipse(in: CGRect(x: c.x - 115, y: c.y - 115, width: 230, height: 230))
}
