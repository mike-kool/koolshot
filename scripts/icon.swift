// Draws the app icon: swift scripts/icon.swift <out.iconset>
import AppKit
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for (pt, x) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let n = pt * x, s = CGFloat(n) / 1024
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: s, y: s)
    let tile = NSBezierPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(srgbRed: 0.10, green: 0.32, blue: 0.36, alpha: 1), ending: NSColor(srgbRed: 0.05, green: 0.17, blue: 0.22, alpha: 1))!.draw(in: tile, angle: -90)
    // The koolShot mark, drawn in the logo's own 120-unit square (y down) laid over the tile: a k whose arm is a markup arrow, inside capture corners.
    ctx.translateBy(x: 100, y: 924); ctx.scaleBy(x: 824.0 / 120, y: -824.0 / 120)
    ctx.setLineCap(.round); ctx.setLineJoin(.round)
    func line(_ p: [(CGFloat, CGFloat)]) { ctx.addLines(between: p.map { CGPoint(x: $0.0, y: $0.1) }); ctx.strokePath() }
    ctx.setStrokeColor(CGColor(srgbRed: 0.50, green: 0.89, blue: 0.85, alpha: 0.9)); ctx.setLineWidth(6)
    line([(22, 40), (22, 22), (33, 22)]); line([(98, 80), (98, 98), (80, 98)]); line([(22, 80), (22, 98), (33, 98)])
    ctx.setStrokeColor(.white); ctx.setLineWidth(12)
    line([(42, 30), (42, 90)]); line([(58, 66), (80, 90)])
    ctx.setStrokeColor(CGColor(srgbRed: 1, green: 0.35, blue: 0.24, alpha: 1))
    line([(44, 74), (86, 30)]); line([(66, 28), (88, 28), (88, 50)])
    try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("icon_\(pt)x\(pt)\(x == 2 ? "@2x" : "").png"))
}
