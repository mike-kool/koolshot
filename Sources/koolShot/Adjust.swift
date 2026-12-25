import AppKit

/// A place to take hold of a chosen area: a corner, a side, or the whole of it.
enum Grip: CaseIterable {
    case topLeft, topRight, bottomRight, bottomLeft, top, right, bottom, left, body
    /// Which side it moves: -1 the left, 1 the right, 0 neither.
    var dx: CGFloat { switch self { case .topLeft, .bottomLeft, .left: -1; case .topRight, .bottomRight, .right: 1; default: 0 } }
    /// -1 the top, 1 the bottom, 0 neither.
    var dy: CGFloat { switch self { case .topLeft, .topRight, .top: -1; case .bottomLeft, .bottomRight, .bottom: 1; default: 0 } }
    @MainActor var cursor: NSCursor {
        if self == .body { return .openHand }
        let at: NSCursor.FrameResizePosition = switch self {
        case .topLeft: .topLeft; case .topRight: .topRight; case .bottomRight: .bottomRight; case .bottomLeft: .bottomLeft
        case .top: .top; case .right: .right; case .bottom: .bottom; case .left, .body: .left
        }
        return NSCursor.frameResize(position: at, directions: .all)
    }
}

/// Changing an area after it has been drawn and before it is used. Everything is in points with y going down.
enum AreaEdit {
    /// The smallest an area can be made.
    static let least: CGFloat = 16
    /// With a set size only the corners are offered, since the shape has to stay the same.
    static func grips(shaped: Bool) -> [Grip] { Array(Grip.allCases.prefix(shaped ? 4 : 8)) }
    static func point(_ g: Grip, on r: CGRect) -> CGPoint {
        CGPoint(x: g.dx < 0 ? r.minX : g.dx > 0 ? r.maxX : r.midX, y: g.dy < 0 ? r.minY : g.dy > 0 ? r.maxY : r.midY)
    }
    /// What a press at `p` takes hold of. With `inside` false, only the outline moves the area, so what is inside it can still be clicked.
    static func grip(at p: CGPoint, on r: CGRect, shaped: Bool, reach: CGFloat = 8, inside: Bool = true) -> Grip? {
        if let g = grips(shaped: shaped).first(where: { let c = point($0, on: r); return abs(c.x - p.x) <= reach && abs(c.y - p.y) <= reach }) { return g }
        if inside { return r.contains(p) ? .body : nil }
        return r.insetBy(dx: -reach, dy: -reach).contains(p) && !r.insetBy(dx: reach, dy: reach).contains(p) ? .body : nil
    }
    /// The area after its grip has been dragged by `d`. It stays inside `edges`, and keeps `shape` when there is one.
    static func move(_ g: Grip, _ r: CGRect, by d: CGPoint, in edges: CGRect, shape: CGSize? = nil) -> CGRect {
        let d = CGPoint(x: d.x.rounded(), y: d.y.rounded())
        if g == .body {
            return CGRect(x: max(edges.minX, min(r.minX + d.x, edges.maxX - r.width)), y: max(edges.minY, min(r.minY + d.y, edges.maxY - r.height)), width: r.width, height: r.height)
        }
        if let shape, g.dx != 0, g.dy != 0 {
            // The opposite corner stays where it is.
            let k = shape.width / shape.height, ax = g.dx < 0 ? r.maxX : r.minX, ay = g.dy < 0 ? r.maxY : r.minY
            let roomW = g.dx < 0 ? ax - edges.minX : edges.maxX - ax, roomH = g.dy < 0 ? ay - edges.minY : edges.maxY - ay
            let w = min(max(r.width + g.dx * d.x, (r.height + g.dy * d.y) * k, least), roomW, roomH * k), h = w / k
            return CGRect(x: g.dx < 0 ? ax - w : ax, y: g.dy < 0 ? ay - h : ay, width: w, height: h)
        }
        var x0 = r.minX, x1 = r.maxX, y0 = r.minY, y1 = r.maxY
        if g.dx < 0 { x0 = min(max(x0 + d.x, edges.minX), x1 - least) } else if g.dx > 0 { x1 = max(min(x1 + d.x, edges.maxX), x0 + least) }
        if g.dy < 0 { y0 = min(max(y0 + d.y, edges.minY), y1 - least) } else if g.dy > 0 { y1 = max(min(y1 + d.y, edges.maxY), y0 + least) }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}

/// koolShot's own pointer for choosing what to capture: the k from the logo, whose arm is an arrow.
/// The tip of that arrow is the exact spot a drag starts from, marked with a ring and two short lines.
@MainActor
enum KCursor {
    /// Where the tip is in the picture, from its top left.
    nonisolated static let tip = CGPoint(x: 22, y: 10)
    static let shared = NSCursor(image: image(), hotSpot: tip)

    static func image(size: CGFloat = 32) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            let s = size / 32
            let t = NSAffineTransform(); t.scale(by: s); t.concat()
            let dark = NSColor(srgbRed: 0.05, green: 0.16, blue: 0.19, alpha: 1), red = NSColor(srgbRed: 1, green: 0.35, blue: 0.24, alpha: 1)
            // The logo's own 120-unit drawing, placed so the arrow's tip (88, 28) lands on the hot spot.
            let k: CGFloat = 0.31
            func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: tip.x + (x - 88) * k, y: tip.y + (y - 28) * k) }
            func stroke(_ color: NSColor, _ width: CGFloat, _ build: (NSBezierPath) -> Void) {
                let p = NSBezierPath(); p.lineWidth = width; p.lineCapStyle = .round; p.lineJoinStyle = .round; build(p); color.setStroke(); p.stroke()
            }
            let letter: (NSBezierPath) -> Void = { p in
                p.move(to: pt(42, 32)); p.line(to: pt(42, 90))
                p.move(to: pt(58, 66)); p.line(to: pt(80, 90))
            }
            let arrow: (NSBezierPath) -> Void = { p in
                p.move(to: pt(44, 74)); p.line(to: pt(86, 30))
                p.move(to: pt(62, 28)); p.line(to: pt(88, 28)); p.line(to: pt(88, 54))
            }
            // Two short lines carry the arrowhead's sides on past the tip, so the four of them cross at it.
            let sight: (NSBezierPath) -> Void = { p in
                p.move(to: NSPoint(x: tip.x + 4.5, y: tip.y)); p.line(to: NSPoint(x: tip.x + 9, y: tip.y))
                p.move(to: NSPoint(x: tip.x, y: tip.y - 4.5)); p.line(to: NSPoint(x: tip.x, y: tip.y - 9))
            }
            // A dark edge under everything keeps it readable on any background.
            stroke(dark, 17 * k) { letter($0); arrow($0) }
            stroke(dark, 3.2, sight)
            stroke(.white, 11 * k, letter)
            stroke(red, 11 * k, arrow)
            stroke(.white, 1.4, sight)
            let ring = NSBezierPath(ovalIn: NSRect(x: tip.x - 2.6, y: tip.y - 2.6, width: 5.2, height: 5.2))
            dark.setFill(); ring.fill()
            let dot = NSBezierPath(ovalIn: NSRect(x: tip.x - 1.5, y: tip.y - 1.5, width: 3, height: 3))
            NSColor.white.setFill(); dot.fill()
            return true
        }
    }
}
