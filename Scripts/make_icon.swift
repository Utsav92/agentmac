// Renders the AgentMac app icon at every macOS size. Usage: swift Scripts/make_icon.swift <appiconset dir>
import AppKit
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(colors: [NSColor(red: 0.26, green: 0.58, blue: 1, alpha: 1), NSColor(red: 0.463, green: 0.404, blue: 0.973, alpha: 1), NSColor(red: 0.706, green: 0.549, blue: 1, alpha: 1)])!.draw(in: body, angle: 110)
    // Window frame
    let win = NSBezierPath(roundedRect: NSRect(x: 240, y: 280, width: 544, height: 464), xRadius: 84, yRadius: 84)
    NSColor.white.withAlphaComponent(0.16).setFill(); win.fill()
    NSColor.white.withAlphaComponent(0.75).setStroke(); win.lineWidth = 20; win.stroke()
    // Four-point spark
    let s = NSBezierPath(), c = NSPoint(x: 512, y: 512), r: CGFloat = 190, k: CGFloat = 34
    s.move(to: NSPoint(x: c.x, y: c.y + r))
    s.curve(to: NSPoint(x: c.x + r, y: c.y), controlPoint1: NSPoint(x: c.x + k, y: c.y + k), controlPoint2: NSPoint(x: c.x + k, y: c.y + k))
    s.curve(to: NSPoint(x: c.x, y: c.y - r), controlPoint1: NSPoint(x: c.x + k, y: c.y - k), controlPoint2: NSPoint(x: c.x + k, y: c.y - k))
    s.curve(to: NSPoint(x: c.x - r, y: c.y), controlPoint1: NSPoint(x: c.x - k, y: c.y - k), controlPoint2: NSPoint(x: c.x - k, y: c.y - k))
    s.curve(to: NSPoint(x: c.x, y: c.y + r), controlPoint1: NSPoint(x: c.x - k, y: c.y + k), controlPoint2: NSPoint(x: c.x - k, y: c.y + k))
    NSColor.white.setFill(); s.fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
var images: [String] = []
for pt in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(pt)@\(scale)x.png"
        try! draw(pt * scale).write(to: dir.appendingPathComponent(name))
        images.append(#"{"idiom":"mac","size":"\#(pt)x\#(pt)","scale":"\#(scale)x","filename":"\#(name)"}"#)
    }
}
try! Data(#"{"images":[\#(images.joined(separator: ","))],"info":{"author":"xcode","version":1}}"#.utf8).write(to: dir.appendingPathComponent("Contents.json"))
