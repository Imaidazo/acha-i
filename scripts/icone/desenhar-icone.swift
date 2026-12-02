import AppKit

// Draws the Acha.i icon at 1024×1024 (macOS icon grid: 824 body, 100 margin): a magnifier with
// the DOS prompt ">_" in the lens. Usage: swift desenhar-icone.swift <saida.png>
let canvas: CGFloat = 1024
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let radius: CGFloat = 185

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func squircle(_ top: NSColor, _ bottom: NSColor) {
    let path = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
    shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.shadowBlurRadius = 24
    shadow.set()
    top.setFill(); path.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: top, ending: bottom)!.draw(in: path, angle: -90)
    // Soft glass highlight on the upper half.
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    let gloss = NSBezierPath(ovalIn: NSRect(x: -60, y: 560, width: 1144, height: 620))
    NSGradient(starting: NSColor.white.withAlphaComponent(0.18), ending: NSColor.white.withAlphaComponent(0))!
        .draw(in: gloss, angle: -90)
    NSGraphicsContext.restoreGraphicsState()
}

/// Magnifying glass: thick ring + handle at 45°. Returns the lens rect.
@discardableResult
func magnifier(center: NSPoint, lens: CGFloat, ring: CGFloat, color ringColor: NSColor,
               lensFill: NSColor?, handle: NSColor) -> NSRect {
    let rect = NSRect(x: center.x - lens / 2, y: center.y - lens / 2, width: lens, height: lens)
    // Handle first, under the ring.
    NSGraphicsContext.saveGraphicsState()
    let s = NSShadow(); s.shadowColor = NSColor.black.withAlphaComponent(0.35); s.shadowBlurRadius = 18
    s.shadowOffset = NSSize(width: 0, height: -8); s.set()
    let t = NSAffineTransform()
    t.translateX(by: center.x, yBy: center.y)
    t.rotate(byDegrees: -45)
    let h = NSBezierPath(roundedRect: NSRect(x: lens / 2 + ring * 0.2, y: -ring * 0.62, width: lens * 0.62, height: ring * 1.24),
                         xRadius: ring * 0.62, yRadius: ring * 0.62)
    h.transform(using: t as AffineTransform)
    handle.setFill(); h.fill()
    // Ring: outer circle minus the lens (even-odd), so the lens shows what is behind it.
    let ringPath = NSBezierPath(ovalIn: rect.insetBy(dx: -ring / 2, dy: -ring / 2))
    ringPath.append(NSBezierPath(ovalIn: rect.insetBy(dx: ring / 2, dy: ring / 2)))
    ringPath.windingRule = .evenOdd
    ringColor.setFill(); ringPath.fill()
    NSGraphicsContext.restoreGraphicsState()
    let inner = NSBezierPath(ovalIn: rect.insetBy(dx: ring / 2, dy: ring / 2))
    if let lensFill { lensFill.setFill(); inner.fill() }
    return rect.insetBy(dx: ring / 2, dy: ring / 2)
}

func render(_ name: String, _ draw: () -> Void) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas), pixelsHigh: Int(canvas),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: name))
}

render(CommandLine.arguments[1]) {
    squircle(color(0x2FD4C4), color(0x1A6FE0))
    let lens = magnifier(center: NSPoint(x: 460, y: 565), lens: 410, ring: 66,
                         color: .white, lensFill: color(0x0B3F8F, 0.35), handle: color(0xF2F6FA))
    // The DOS prompt: a chevron and the cursor block.
    NSGraphicsContext.saveGraphicsState()
    let s = NSShadow(); s.shadowColor = NSColor.black.withAlphaComponent(0.18); s.shadowBlurRadius = 12; s.set()
    NSColor.white.setFill()
    NSBezierPath(roundedRect: NSRect(x: lens.midX + 12, y: lens.midY - 78, width: 92, height: 40), xRadius: 10, yRadius: 10).fill()
    let chevron = NSBezierPath()
    chevron.lineWidth = 42; chevron.lineCapStyle = .round; chevron.lineJoinStyle = .round
    chevron.move(to: NSPoint(x: lens.midX - 100, y: lens.midY + 62))
    chevron.line(to: NSPoint(x: lens.midX - 28, y: lens.midY))
    chevron.line(to: NSPoint(x: lens.midX - 100, y: lens.midY - 62))
    NSColor.white.setStroke(); chevron.stroke()
    NSGraphicsContext.restoreGraphicsState()
}
