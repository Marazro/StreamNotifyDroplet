// Builds the Store screenshots in Assets/ from the harness's sample shots.
//
//   STREAMNOTIFY_SAMPLES=1 STREAMNOTIFY_SAMPLE_CARD=twitch droppykit run -- --page hud --shots ./shots/sample-twitch
//   STREAMNOTIFY_SAMPLES=1 STREAMNOTIFY_SAMPLE_VERTICAL=1 droppykit run -- --page shelf-widget --shots ./shots/sample-vertical
//   STREAMNOTIFY_SAMPLES=1 droppykit run -- --page shelf-widget  --shots ./shots/sample-widget
//   STREAMNOTIFY_SAMPLES=1 droppykit run -- --page settings-pane --shots ./shots/sample-settings
//   swift .droppykit/tools/make_store_screenshots.swift .
//
// Each notch surface is cut out of the harness stage (the stage's blue is
// keyed away by a flood fill from the edges) and laid on Stream Notify's own
// night backdrop, hanging from the top edge like the real notch.

import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let canvas = CGSize(width: 1600, height: 800)

// MARK: Bitmap helpers

struct Bitmap {
    var width: Int, height: Int
    var pixels: [UInt8] // RGBA

    init(cgImage: CGImage) {
        width = cgImage.width; height = cgImage.height
        pixels = [UInt8](repeating: 0, count: width * height * 4)
        let ctx = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
    }

    func cgImage() -> CGImage {
        var copy = pixels
        let ctx = CGContext(data: &copy, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return ctx.makeImage()!
    }
}

func load(_ path: String) -> CGImage {
    let image = NSImage(contentsOf: root.appendingPathComponent(path))!
    return image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
}

/// Crops `rect` (top-left origin, pixels), keys the stage blue away and trims
/// to what is left.
func cutOut(_ image: CGImage, _ rect: CGRect) -> CGImage {
    let cropped = image.cropping(to: rect)!
    var bitmap = Bitmap(cgImage: cropped)
    let w = bitmap.width, h = bitmap.height
    func isStage(_ i: Int) -> Bool {
        let r = Int(bitmap.pixels[i * 4]), g = Int(bitmap.pixels[i * 4 + 1]), b = Int(bitmap.pixels[i * 4 + 2])
        return b > 35 && b > r + 22 && b > g + 22
    }
    var visited = [Bool](repeating: false, count: w * h)
    var stack: [Int] = []
    for x in 0..<w { stack.append(x); stack.append((h - 1) * w + x) }
    for y in 0..<h { stack.append(y * w); stack.append(y * w + w - 1) }
    while let i = stack.popLast() {
        if visited[i] || !isStage(i) { continue }
        visited[i] = true
        bitmap.pixels[i * 4 + 0] = 0; bitmap.pixels[i * 4 + 1] = 0
        bitmap.pixels[i * 4 + 2] = 0; bitmap.pixels[i * 4 + 3] = 0
        let x = i % w, y = i / w
        if x > 0 { stack.append(i - 1) }
        if x < w - 1 { stack.append(i + 1) }
        if y > 0 { stack.append(i - w) }
        if y < h - 1 { stack.append(i + w) }
    }
    // Soften the keyed edge: a pixel next to a keyed one keeps half its alpha.
    var minX = w, minY = h, maxX = 0, maxY = 0
    for y in 0..<h { for x in 0..<w where bitmap.pixels[(y * w + x) * 4 + 3] > 0 {
        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
    } }
    let keyed = bitmap.cgImage()
    // The image's y axis for cropping is top-down.
    return keyed.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))!
}

// MARK: Backdrop

func drawBackdrop(_ ctx: CGContext, accent: NSColor) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let base = CGGradient(colorsSpace: space, colors: [
        NSColor(srgbRed: 0.05, green: 0.04, blue: 0.16, alpha: 1).cgColor,
        NSColor(srgbRed: 0.13, green: 0.05, blue: 0.30, alpha: 1).cgColor,
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(base, start: CGPoint(x: 0, y: canvas.height), end: CGPoint(x: canvas.width, y: 0), options: [])

    func glow(_ color: NSColor, at point: CGPoint, radius: CGFloat, alpha: CGFloat) {
        let g = CGGradient(colorsSpace: space, colors: [color.withAlphaComponent(alpha).cgColor, color.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(g, startCenter: point, startRadius: 0, endCenter: point, endRadius: radius, options: [])
    }
    let purple = NSColor(srgbRed: 0x91 / 255, green: 0x46 / 255, blue: 1, alpha: 1)
    let blush = NSColor(srgbRed: 1, green: 0.3, blue: 0.45, alpha: 1)
    glow(purple, at: CGPoint(x: 260, y: 120), radius: 820, alpha: 0.55)
    glow(blush, at: CGPoint(x: 1420, y: 60), radius: 620, alpha: 0.22)
    glow(accent, at: CGPoint(x: canvas.width / 2, y: canvas.height - 120), radius: 700, alpha: 0.30)

    // Broadcast rings radiating from the bottom centre, very faint.
    ctx.setLineWidth(2)
    for i in 1...9 {
        let r = CGFloat(i) * 150
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.05 - CGFloat(i) * 0.004).cgColor)
        ctx.addArc(center: CGPoint(x: canvas.width / 2, y: -80), radius: r, startAngle: 0.15, endAngle: .pi - 0.15, clockwise: false)
        ctx.strokePath()
    }

    // Stars, the same on every run.
    var seed: UInt64 = 42
    func next() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 33) / CGFloat(1 << 31) }
    for _ in 0..<140 {
        let p = CGPoint(x: next() * canvas.width, y: next() * canvas.height)
        let s = 0.8 + next() * 2.2
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.15 + next() * 0.5).cgColor)
        ctx.fillEllipse(in: CGRect(x: p.x, y: p.y, width: s, height: s))
    }

    // The screen's top edge, where the notch hangs.
    ctx.setFillColor(NSColor.black.cgColor)
    ctx.fill(CGRect(x: 0, y: canvas.height - 6, width: canvas.width, height: 6))
}

/// A headline and a line under it, centred in the lower part of the canvas.
func caption(_ title: String, _ subtitle: String, centerY: CGFloat) {
    let style = NSMutableParagraphStyle(); style.alignment = .center
    let t = NSAttributedString(string: title, attributes: [
        .font: NSFont.systemFont(ofSize: 58, weight: .bold), .foregroundColor: NSColor.white, .paragraphStyle: style])
    let s = NSAttributedString(string: subtitle, attributes: [
        .font: NSFont.systemFont(ofSize: 28, weight: .medium), .foregroundColor: NSColor.white.withAlphaComponent(0.72), .paragraphStyle: style])
    t.draw(in: CGRect(x: 80, y: centerY, width: canvas.width - 160, height: 76))
    s.draw(in: CGRect(x: 80, y: centerY - 50, width: canvas.width - 160, height: 40))
}

func render(_ name: String, accent: NSColor, draw: (CGContext) -> Void) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas.width), pixelsHigh: Int(canvas.height),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.interpolationQuality = .high
    drawBackdrop(ctx, accent: accent)
    draw(ctx)
    NSGraphicsContext.restoreGraphicsState()
    let url = root.appendingPathComponent("Assets/\(name)")
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
    print("wrote", url.path)
}

/// Hangs a cut-out from the top edge, centred, `width` points wide.
func hang(_ image: CGImage, width: CGFloat, in ctx: CGContext) {
    let scale = width / CGFloat(image.width)
    let size = CGSize(width: width, height: CGFloat(image.height) * scale)
    let rect = CGRect(x: (canvas.width - size.width) / 2, y: canvas.height - size.height, width: size.width, height: size.height)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 60, color: NSColor.black.withAlphaComponent(0.6).cgColor)
    ctx.draw(image, in: rect)
    ctx.restoreGState()
}

/// Lays a panel in the middle with rounded corners and a shadow.
func panel(_ image: CGImage, width: CGFloat, top: CGFloat, in ctx: CGContext) {
    let scale = width / CGFloat(image.width)
    let size = CGSize(width: width, height: CGFloat(image.height) * scale)
    let rect = CGRect(x: (canvas.width - size.width) / 2, y: canvas.height - top - size.height, width: size.width, height: size.height)
    let path = CGPath(roundedRect: rect, cornerWidth: 28, cornerHeight: 28, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -20), blur: 70, color: NSColor.black.withAlphaComponent(0.65).cgColor)
    ctx.addPath(path); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(path); ctx.clip()
    ctx.draw(image, in: rect)
    ctx.restoreGState()
}

let purple = NSColor(srgbRed: 0x91 / 255, green: 0x46 / 255, blue: 1, alpha: 1)

// Stage rectangles in the harness shots (2360 x 1652, top-left origin).

let deep = NSColor(srgbRed: 0.42, green: 0.18, blue: 0.9, alpha: 1)
let cardStage = CGRect(x: 1010, y: 1378, width: 790, height: 250)
let rowStage = CGRect(x: 900, y: 545, width: 1005, height: 330)
let listStage = CGRect(x: 900, y: 545, width: 1005, height: 631)

render("screenshot-1.png", accent: purple) { ctx in
    hang(cutOut(load("shots/sample-twitch/hud.png"), cardStage), width: 1180, in: ctx)
    caption("Know the moment they go live", "A card in the notch with their picture, category and title.", centerY: 180)
}
render("screenshot-2.png", accent: deep) { ctx in
    hang(cutOut(load("shots/sample-widget/shelf-widget.png"), rowStage), width: 1100, in: ctx)
    caption("Everyone you follow", "Live first with a red ring. A bell decides who gets a card.", centerY: 150)
}
render("screenshot-3.png", accent: purple) { ctx in
    hang(cutOut(load("shots/sample-vertical/shelf-widget.png"), listStage), width: 820, in: ctx)
    caption("Or as a list", "Category, uptime and viewers at a glance.", centerY: 110)
}
render("screenshot-4.png", accent: deep) { ctx in
    let shot = load("shots/sample-settings/settings-pane.png")
    panel(shot.cropping(to: CGRect(x: 690, y: 400, width: 1440, height: 1252))!, width: 1100, top: 60, in: ctx)
}
