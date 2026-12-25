import AppKit

/// The koolShot mark for the menu bar: the k whose arm is a markup arrow, inside capture corners.
/// One colour (a template image), so macOS tints it to suit a light or dark menu bar like every other menu bar icon.
enum MenuIcon {
    static func image(size: CGFloat = 18) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            // Drawn in the logo's own 120-unit square, showing the part from 15 to 105.
            let t = NSAffineTransform(); t.scale(by: size / 90); t.translateX(by: -15, yBy: -15); t.concat()
            NSColor.black.setStroke()
            func stroke(_ width: CGFloat, _ build: (NSBezierPath) -> Void) {
                let p = NSBezierPath(); p.lineWidth = width; p.lineCapStyle = .round; p.lineJoinStyle = .round; build(p); p.stroke()
            }
            func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x, y: y) }
            stroke(6) { p in // capture corners: top left, bottom right, bottom left (the arrow points out of the open one)
                p.move(to: pt(21, 40)); p.line(to: pt(21, 21)); p.line(to: pt(34, 21))
                p.move(to: pt(99, 80)); p.line(to: pt(99, 99)); p.line(to: pt(80, 99))
                p.move(to: pt(21, 80)); p.line(to: pt(21, 99)); p.line(to: pt(34, 99))
            }
            stroke(11) { p in // the k: stem, leg, and the arm that is an arrow
                p.move(to: pt(42, 32)); p.line(to: pt(42, 90))
                p.move(to: pt(58, 66)); p.line(to: pt(80, 90))
                p.move(to: pt(44, 74)); p.line(to: pt(86, 30))
                p.move(to: pt(66, 28)); p.line(to: pt(88, 28)); p.line(to: pt(88, 50))
            }
            return true
        }
        img.isTemplate = true
        return img
    }
}
