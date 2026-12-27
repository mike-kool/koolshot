import AppKit
import SwiftUI

/// The box around a chosen area: dashes in the toolbar's color, each with a fine dark edge, and a soft light running round it.
/// It lies wholly outside the area, and is never in a screenshot or recording.
/// Each side is a thin strip of its own and the light is a few small pictures that move, so a box as big as the screen costs no more than a small one.
final class AreaOutline: NSView {
    static let width: CGFloat = 3, key = "areaChaser"
    private static let dash: CGFloat = 14, gap: CGFloat = 9, lap = 5.0
    /// Whether the light runs. It's a choice in Settings, and off when the Mac is set to reduce motion.
    static var moves: Bool { (Prefs.defaults.object(forKey: key) as? Bool ?? true) && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private let edges = (0..<4).map { _ in CAShapeLayer() }, dashes = (0..<4).map { _ in CAShapeLayer() }
    /// Two lights, opposite each other, each with a fading tail.
    private let lights = (0..<16).map { _ in CALayer() }
    private var colors: ToolbarTheme.Pointer?, was = CGSize.zero, moving = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        for l in edges as [CALayer] + dashes + lights { layer?.addSublayer(l) }
        for (i, l) in lights.enumerated() {
            let step = CGFloat(i % 8), size = 14 - step
            l.bounds = CGRect(x: 0, y: 0, width: size, height: size); l.opacity = Float(0.8 * pow(0.72, step)); l.contentsGravity = .resizeAspect
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Where the box goes for an area: just outside it, or at the screen's edge where the area reaches that.
    static func box(around area: CGRect, in screen: CGRect) -> CGRect { area.insetBy(dx: -width, dy: -width).intersection(screen) }
    func show(_ box: CGRect) {
        frame = box
        let now = ToolbarPrefs.shared.theme.pointer, move = Self.moves
        guard box.size != was || now != colors || move != moving else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if now != colors { paint(now) }
        colors = now; was = box.size; moving = move
        place(box.size)
        CATransaction.commit()
    }
    private func paint(_ c: ToolbarTheme.Pointer) {
        // One color with clear gaps. The dark edge under each dash is half a point wider all round.
        for d in edges { d.strokeColor = c.edge.withAlphaComponent(0.8).cgColor; d.fillColor = nil; d.lineWidth = Self.width; d.lineDashPattern = [NSNumber(value: Self.dash + 1), NSNumber(value: Self.gap - 1)] }
        for d in dashes { d.strokeColor = c.line.cgColor; d.fillColor = nil; d.lineWidth = Self.width - 1; d.lineDashPattern = [NSNumber(value: Self.dash), NSNumber(value: Self.gap)] }
        let glow = NSImage(size: NSSize(width: 40, height: 40), flipped: false) { r in
            NSGradient(colorsAndLocations: (NSColor.white, 0), (NSColor.white.withAlphaComponent(0.9), 0.16), (c.line.withAlphaComponent(0.5), 0.42), (c.line.withAlphaComponent(0), 1))?.draw(in: NSBezierPath(ovalIn: r), relativeCenterPosition: .zero)
            return true
        }.cgImage(forProposedRect: nil, context: nil, hints: nil)
        lights.forEach { $0.contents = glow }
    }
    private func place(_ s: CGSize) {
        let w = Self.width, h = w / 2
        // Going round clockwise from the top left: top, right, bottom, left.
        let sides: [(CGRect, CGPoint, CGPoint)] = [
            (CGRect(x: 0, y: s.height - w, width: s.width, height: w), CGPoint(x: h, y: s.height - h), CGPoint(x: s.width - h, y: s.height - h)),
            (CGRect(x: s.width - w, y: 0, width: w, height: s.height), CGPoint(x: s.width - h, y: s.height - h), CGPoint(x: s.width - h, y: h)),
            (CGRect(x: 0, y: 0, width: s.width, height: w), CGPoint(x: s.width - h, y: h), CGPoint(x: h, y: h)),
            (CGRect(x: 0, y: 0, width: w, height: s.height), CGPoint(x: h, y: h), CGPoint(x: h, y: s.height - h)),
        ]
        let clock = CACurrentMediaTime(), turn = Self.dash + Self.gap
        var gone: CGFloat = 0
        for (i, (r, a, b)) in sides.enumerated() {
            let p = CGMutablePath()
            p.move(to: CGPoint(x: a.x - r.minX, y: a.y - r.minY)); p.addLine(to: CGPoint(x: b.x - r.minX, y: b.y - r.minY))
            // The dashes carry on round each corner instead of starting again.
            let from = gone.truncatingRemainder(dividingBy: turn)
            gone += hypot(b.x - a.x, b.y - a.y)
            for (d, ahead) in [(edges[i], CGFloat(0.5)), (dashes[i], 0)] {
                d.frame = r; d.path = p; d.lineDashPhase = from + ahead
                d.removeAnimation(forKey: "march")
                guard moving else { continue }
                let m = CABasicAnimation(keyPath: "lineDashPhase")
                m.fromValue = from + ahead + turn; m.toValue = from + ahead; m.duration = 1.2; m.repeatCount = .infinity
                m.beginTime = (clock / m.duration).rounded(.down) * m.duration // in step with where it was before the size changed
                d.add(m, forKey: "march")
            }
        }
        let way = CGMutablePath(); way.move(to: sides[0].1); for x in sides { way.addLine(to: x.2) }
        for (i, l) in lights.enumerated() {
            l.isHidden = !moving
            l.removeAnimation(forKey: "run")
            guard moving else { continue }
            let k = CAKeyframeAnimation(keyPath: "position")
            k.path = way; k.calculationMode = .paced; k.duration = Self.lap; k.repeatCount = .infinity
            // Each part of the tail is a moment behind the one before, and the second light half a lap behind the first.
            let behind = Double(i % 8) * min(0.022, 12 / max(1, Double(gone)) * Self.lap) + (i < 8 ? 0 : Self.lap / 2)
            k.beginTime = (clock / Self.lap).rounded(.down) * Self.lap - Self.lap + behind
            l.add(k, forKey: "run")
        }
    }
    /// For checking: whether the light is running, and the box drawn as it is now.
    var isRunning: Bool { lights.contains { $0.animation(forKey: "run") != nil } }
}

/// The outline in a SwiftUI view, for the picture in Settings.
struct OutlinePicture: NSViewRepresentable {
    let area: CGRect, moves: Bool, colors: ToolbarTheme.Pointer
    func makeNSView(context: Context) -> NSView { let v = NSView(); v.addSubview(AreaOutline()); return v }
    func updateNSView(_ v: NSView, context: Context) { (v.subviews.first as? AreaOutline)?.show(area.insetBy(dx: -AreaOutline.width, dy: -AreaOutline.width)) }
}
