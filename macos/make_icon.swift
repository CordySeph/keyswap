// Renders the app icon (A ⇄ ก on a rounded square) into an .iconset directory.
// Usage: swift macos/make_icon.swift <out.iconset>
import Cocoa

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // Background: macOS-style squircle-ish rounded rect with a soft blue gradient.
    let inset = s * 0.06
    let rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let bg = NSBezierPath(roundedRect: rect, xRadius: s * 0.22, yRadius: s * 0.22)
    NSGradient(colors: [NSColor(red: 0.20, green: 0.52, blue: 1.0, alpha: 1),
                        NSColor(red: 0.10, green: 0.30, blue: 0.85, alpha: 1)])!.draw(in: bg, angle: -90)

    // Classic "translate" mark: a white tile with "A" overlapped by an outlined tile with "ก".
    let white = NSColor.white
    let blue = NSColor(red: 0.12, green: 0.36, blue: 0.92, alpha: 1)
    let tile = s * 0.36, r = s * 0.07
    func glyph(_ t: String, in box: NSRect, color: NSColor) {
        let f = NSFont.systemFont(ofSize: tile * 0.68, weight: .bold)
        let str = NSAttributedString(string: t, attributes: [.font: f, .foregroundColor: color])
        let b = str.size()
        str.draw(at: NSPoint(x: box.midX - b.width / 2, y: box.midY - b.height / 2))
    }
    let back = NSRect(x: s * 0.2, y: s * 0.44, width: tile, height: tile)
    let front = NSRect(x: s * 0.44, y: s * 0.2, width: tile, height: tile)
    white.setFill()
    NSBezierPath(roundedRect: back, xRadius: r, yRadius: r).fill()
    glyph("A", in: back, color: blue)
    // Front tile: blue gap ring separates it from the back tile, then white outline.
    blue.setFill()
    NSBezierPath(roundedRect: front.insetBy(dx: -s * 0.025, dy: -s * 0.025), xRadius: r * 1.3, yRadius: r * 1.3).fill()
    let outline = NSBezierPath(roundedRect: front.insetBy(dx: s * 0.01, dy: s * 0.01), xRadius: r, yRadius: r)
    outline.lineWidth = s * 0.03
    white.setStroke(); outline.stroke()
    glyph("ก", in: front, color: white)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: URL(fileURLWithPath: "\(out)/icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(base)x\(base)@2x.png"))
}
