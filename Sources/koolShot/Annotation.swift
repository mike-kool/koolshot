import AppKit
import CoreImage
import Vision

enum Tool: String, CaseIterable {
    case select, crop, arrow, line, rect, oval, pen, highlighter, text, counter, blur, spotlight, magnifier, ruler, splat, zoom, image, camera
    /// Tools with a toolbar button; pictures arrive by pasting or capturing.
    static let buttons = allCases.filter { $0 != .image && $0 != .camera }

    /// Drawn stroke after stroke, so finished strokes aren't selected.
    /// Looks the same whatever is under it.
    var standsAlone: Bool { ![.highlighter, .blur, .magnifier, .image, .camera].contains(self) }
    var isFreehand: Bool { self == .pen || self == .highlighter }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .arrow: "arrow.up.right"
        case .line: "line.diagonal"
        case .rect: "rectangle"
        case .oval: "circle"
        case .pen: "scribble"
        case .highlighter: "highlighter"
        case .text: "textformat"
        case .counter: "1.circle.fill"
        case .blur: "square.grid.3x3.fill"
        case .spotlight: "flashlight.on.fill"
        case .magnifier: "plus.magnifyingglass"
        case .ruler: "ruler"
        case .splat: "burst.fill"
        case .zoom: "arrow.up.left.and.arrow.down.right"
        case .crop: "crop"
        case .image: "photo"
        case .camera: "web.camera"
        }
    }
    var key: String {
        switch self {
        case .select: "v"
        case .arrow: "a"
        case .line: "l"
        case .rect: "r"
        case .oval: "o"
        case .pen: "p"
        case .highlighter: "h"
        case .text: "t"
        case .counter: "n"
        case .blur: "b"
        case .spotlight: "s"
        case .magnifier: "m"
        case .ruler: "u"
        case .splat: "x"
        case .zoom: "z"
        case .crop: "c"
        case .image, .camera: ""
        }
    }
    var title: String {
        switch self {
        case .rect: "Rectangle"
        case .counter: "Number"
        case .pen: "Pen"
        default: rawValue.capitalized
        }
    }
}

enum Fill: Int, CaseIterable {
    case outline, rounded, tint, solid
    var title: String { ["Outline", "Rounded outline", "Tinted", "Solid (hides what's under it)"][rawValue] }
    var symbol: String { ["square", "app", "square.lefthalf.filled", "square.fill"][rawValue] }
}

enum TextLook: Int, CaseIterable {
    case plain, outline, label
    var title: String { ["Plain", "Outlined", "On a colored label"][rawValue] }
    var symbol: String { ["character", "a.square", "a.square.fill"][rawValue] }
}

/// One mark. Points are image pixels, with y going down.
struct Annotation: Identifiable {
    var id = UUID()
    var tool: Tool
    var points: [CGPoint]
    var color: NSColor
    var level: Int
    var text = ""
    var number = 0
    var fill = Fill.outline
    var look = TextLook.plain
    var image: CGImage?
    /// A picture from the logo library: drawn on top of the capture like any other mark, where a pasted picture is part of the page.
    var logo = false
    /// Clockwise turn around the middle, in radians.
    var angle: CGFloat = 0
    /// How much the line or letter size has been scaled by dragging a corner.
    var grow: CGFloat = 1
    /// When it shows in a video, in seconds. Nil means the whole time.
    var span: ClosedRange<Double>?
    /// For the camera, its outline is kept in `number`.
    var cameraShape: CameraShape { get { CameraShape(rawValue: number) ?? .circle } set { number = newValue.rawValue } }
    /// Turned off in the layers list: not drawn and not saved into the picture or video, but kept.
    var hidden = false
    /// Can't be clicked or dragged in the picture until it's unlocked in the layers list.
    var locked = false
    func shows(at t: Double?) -> Bool { !hidden && (t.flatMap { t in span.map { $0.contains(t) } } ?? true) }
    /// What it's called in the layers list.
    var layerName: String {
        switch tool {
        case .text: text.isEmpty ? "Text" : "“\(text.prefix(18))\(text.count > 18 ? "…" : "")”"
        case .counter: "Step \(number)"
        case .image: logo ? (text.isEmpty ? "Logo" : "Logo: \(text.prefix(16))") : "Picture"
        case .camera: "Camera"
        default: tool.title
        }
    }

    func strokeWidth(_ scale: CGFloat) -> CGFloat { [2.5, 4, 7][level] * scale * grow }
    func font(_ scale: CGFloat) -> NSFont { .systemFont(ofSize: [16, 24, 38][level] * scale * grow, weight: .semibold) }
    func counterRadius(_ scale: CGFloat) -> CGFloat { [11, 15, 22][level] * scale * grow }
    func textAttributes(_ scale: CGFloat) -> [NSAttributedString.Key: Any] {
        [.font: font(scale), .foregroundColor: look == .label ? color.readable : color]
    }

    func bounds(_ scale: CGFloat) -> CGRect {
        guard let first = points.first else { return .null }
        switch tool {
        case .text:
            return CGRect(origin: first, size: (text as NSString).size(withAttributes: textAttributes(scale)))
        case .counter:
            let r = counterRadius(scale)
            return CGRect(x: first.x - r, y: first.y - r, width: r * 2, height: r * 2)
        default:
            var r = CGRect(origin: first, size: .zero)
            for p in points { r = r.union(CGRect(origin: p, size: .zero)) }
            return r
        }
    }

    // MARK: Moving, scaling and turning

    /// The unturned box the corner handles sit on.
    func box(_ scale: CGFloat) -> CGRect {
        let pad = tool == .pen ? strokeWidth(scale) / 2 : tool == .highlighter ? strokeWidth(scale) * 2.5 : 0
        let letter = tool == .text && look == .label ? font(scale).pointSize : 0
        return bounds(scale).insetBy(dx: -pad - letter * 0.35, dy: -pad - letter * 0.12)
    }
    func center(_ scale: CGFloat) -> CGPoint { let b = bounds(scale); return CGPoint(x: b.midX, y: b.midY) }
    /// Arrows, lines and rulers turn by dragging an end. Blur and spotlight stay square to the picture.
    var canTurn: Bool { [.rect, .oval, .pen, .highlighter, .text, .image, .splat].contains(tool) }
    /// These keep their proportions, and their line or letter size follows.
    var scalesWhole: Bool { [.pen, .highlighter, .text, .counter].contains(tool) }

    /// Draggable points, in image pixels. For boxes, 0 and 1 are opposite corners, and so are 2 and 3.
    func handles(_ scale: CGFloat) -> [CGPoint] {
        guard let a = points.first, let b = points.last else { return [] }
        if [.arrow, .line, .ruler].contains(tool) { return [a, b] }
        let r = box(scale), whole = scalesWhole, c = center(scale)
        let p = whole ? CGPoint(x: r.minX, y: r.minY) : a, q = whole ? CGPoint(x: r.maxX, y: r.maxY) : b
        return [p, q, CGPoint(x: p.x, y: q.y), CGPoint(x: q.x, y: p.y)].map { turn($0, around: c, by: angle) }
    }
    static func opposite(_ i: Int) -> Int { [1, 0, 3, 2][i] }

    mutating func moveHandle(_ i: Int, to p: CGPoint, scale: CGFloat) {
        if [.arrow, .line, .ruler].contains(tool) { points[i] = p; return }
        let all = handles(scale), fixed = all[Self.opposite(i)]
        if scalesWhole {
            let v = CGPoint(x: all[i].x - fixed.x, y: all[i].y - fixed.y), len = v.x * v.x + v.y * v.y
            guard len > 0 else { return }
            let k = min(max(((p.x - fixed.x) * v.x + (p.y - fixed.y) * v.y) / len, 0.2 / grow), 12 / grow)
            let c = center(scale)
            points = points.map { CGPoint(x: c.x + ($0.x - c.x) * k, y: c.y + ($0.y - c.y) * k) }
            grow *= k
            pin(Self.opposite(i), at: fixed, scale: scale)
            return
        }
        // The far corner stays put, so the box gets a new middle to turn around.
        let mid = CGPoint(x: (fixed.x + p.x) / 2, y: (fixed.y + p.y) / 2)
        let near = angle == 0 ? p : turn(p, around: mid, by: -angle), far = angle == 0 ? fixed : turn(fixed, around: mid, by: -angle)
        switch i {
        case 0: points = [near, far]
        case 1: points = [far, near]
        case 2: points = [CGPoint(x: near.x, y: far.y), CGPoint(x: far.x, y: near.y)]
        default: points = [CGPoint(x: far.x, y: near.y), CGPoint(x: near.x, y: far.y)]
        }
    }
    /// Slides the mark so one of its corners is where it was.
    mutating func pin(_ corner: Int, at p: CGPoint, scale: CGFloat) {
        let now = handles(scale)[corner]
        move(by: CGPoint(x: p.x - now.x, y: p.y - now.y))
    }
    mutating func move(by d: CGPoint) { points = points.map { CGPoint(x: $0.x + d.x, y: $0.y + d.y) } }

    /// With edgeOnly, the inside of a shape doesn't count, so new marks can be drawn there.
    func hit(_ point: CGPoint, scale: CGFloat, edgeOnly: Bool = false) -> Bool {
        let p = angle == 0 ? point : turn(point, around: center(scale), by: -angle)
        let slop = strokeWidth(scale) / 2 + 6 * scale
        switch tool {
        case .rect, .oval, .blur, .spotlight, .magnifier, .image, .splat, .camera, .zoom:
            let b = bounds(scale)
            return b.insetBy(dx: -slop, dy: -slop).contains(p) && !(edgeOnly && b.insetBy(dx: slop, dy: slop).contains(p))
        case .arrow, .line, .ruler, .pen, .highlighter:
            let reach = tool == .highlighter ? slop + strokeWidth(scale) * 2 : slop
            return zip(points, points.dropFirst()).contains { distance(p, $0, $1) <= reach }
        default:
            return box(scale).insetBy(dx: -slop, dy: -slop).contains(p)
        }
    }

    /// Too small to be deliberate: a click rather than a drag.
    func isTiny(_ scale: CGFloat) -> Bool {
        if tool == .text { return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if tool == .counter { return false }
        let b = bounds(scale)
        return max(b.width, b.height) < 4 * scale
    }
}

/// A blob of paint with arms and stray drops. The same seed always gives the same shape, so it survives saving, undo and resizing.
enum Splat {
    /// The size of one placed with a click, in points.
    static let click: CGFloat = 140
    /// The body first, then the drops.
    static func shapes(seed: Int, in r: CGRect) -> [CGPath] {
        var s = UInt64(truncatingIfNeeded: seed) &* 2862933555777941757 &+ 3037000493
        func rnd() -> CGFloat { s = s &* 6364136223846793005 &+ 1442695040888963407; return CGFloat((s >> 33) % 10000) / 10000 }
        let n = Int(6 + rnd() * 4), p1 = rnd() * 2 * .pi, p2 = rnd() * 2 * .pi
        let arms = (0..<n).map { i in (angle: (CGFloat(i) + rnd() * 0.7) * 2 * .pi / CGFloat(n), reach: 0.08 + rnd() * 0.15, width: 0.14 + rnd() * 0.11) }
        func radius(_ t: CGFloat) -> CGFloat {
            arms.reduce(0.22 * (1 + 0.10 * sin(3 * t + p1) + 0.06 * sin(5 * t + p2))) { sum, a in
                let d = atan2(sin(t - a.angle), cos(t - a.angle))
                return sum + a.reach * exp(-(d / a.width) * (d / a.width))
            }
        }
        func at(_ t: CGFloat, _ rho: CGFloat) -> CGPoint { CGPoint(x: r.midX + cos(t) * rho * r.width, y: r.midY + sin(t) * rho * r.height) }
        let steps = 160, pts = (0..<steps).map { i -> CGPoint in let t = CGFloat(i) / CGFloat(steps) * 2 * .pi; return at(t, radius(t)) }
        func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        let body = CGMutablePath()
        body.move(to: mid(pts[steps - 1], pts[0]))
        for i in 0..<steps { body.addQuadCurve(to: mid(pts[i], pts[(i + 1) % steps]), control: pts[i]) }
        body.closeSubpath()
        var all: [CGPath] = [body]
        for a in arms where rnd() > 0.3 {
            let size = 0.012 + rnd() * 0.022, far = min(0.5 - size, radius(a.angle) + size + 0.015 + rnd() * 0.04)
            let c = at(a.angle + (rnd() - 0.5) * 0.12, far), d = size * min(r.width, r.height)
            all.append(CGPath(ellipseIn: CGRect(x: c.x - d, y: c.y - d, width: d * 2, height: d * 2), transform: nil))
        }
        return all
    }
}

func turn(_ p: CGPoint, around c: CGPoint, by a: CGFloat) -> CGPoint {
    let dx = p.x - c.x, dy = p.y - c.y
    return CGPoint(x: c.x + dx * cos(a) - dy * sin(a), y: c.y + dx * sin(a) + dy * cos(a))
}

func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
    let dx = b.x - a.x, dy = b.y - a.y, len = dx * dx + dy * dy
    let t = len == 0 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len))
    return hypot(p.x - a.x - t * dx, p.y - a.y - t * dy)
}

func rectBetween(_ a: CGPoint, _ b: CGPoint) -> CGRect {
    CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
}

/// Draws the screenshot and its marks. The window and the exported file share this code,
/// so what you copy is what you see.
final class Renderer {
    private(set) var image: CGImage
    let scale: CGFloat
    private var picture: NSImage
    /// The camera's picture for the moment being shown, when the recording has one.
    var camera: CGImage?
    /// Trades smooth scaling for speed while a video plays.
    var quick = false
    private static let ci = CIContext()
    private var pixelCache: (key: [String], picture: NSImage, area: CGRect)?
    var full: CGRect { CGRect(x: 0, y: 0, width: image.width, height: image.height) }

    init(image: CGImage, scale: CGFloat) {
        self.image = image
        self.scale = scale
        picture = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    /// Whether to draw marks that are only guides for the person editing, like the box a video zooms in on.
    var guides = false

    /// For drawing marks on nothing.
    convenience init(size: CGSize, scale: CGFloat) {
        let c = CGContext(data: nil, width: max(1, Int(size.width)), height: max(1, Int(size.height)), bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        self.init(image: c.makeImage()!, scale: scale)
    }
    /// Swaps in another frame of the same video.
    func show(_ frame: CGImage) {
        image = frame
        picture = NSImage(cgImage: frame, size: NSSize(width: frame.width, height: frame.height))
        pixelCache = nil
    }
    /// Only the marks, on a clear background.
    func overlay(_ marks: [Annotation], page: CGRect) -> CGImage? {
        bitmap(page) {
            self.drawSpotlights(marks.filter { $0.tool == .spotlight }, page: page)
            for m in marks where m.tool != .spotlight { self.drawMark(m) }
        }
    }

    /// The picture plus anything pasted onto it, pixelated.
    private func pixelated(_ images: [Annotation]) -> (NSImage, CGRect) {
        let key = images.map { "\($0.id) \($0.points) \($0.angle)" }
        if let c = pixelCache, c.key == key { return (c.picture, c.area) }
        let area = images.reduce(full) { area, m in m.handles(scale).reduce(area) { $0.union(CGRect(origin: $1, size: .zero)) } }.integral
        let source = images.isEmpty ? image : bitmap(area) { NSColor.white.setFill(); area.fill(); self.drawPictures(images) } ?? image
        let input = CIImage(cgImage: source)
        // Blur first, so each block averages its surroundings and small text can't be read back.
        let out = input.clampedToExtent()
            .applyingGaussianBlur(sigma: 10 * scale)
            .applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: 16 * scale, kCIInputCenterKey: CIVector(x: 0, y: 0)])
            .cropped(to: input.extent)
        // Never fall back to showing what was meant to be hidden.
        let picture = Self.ci.createCGImage(out, from: input.extent).map { NSImage(cgImage: $0, size: area.size) }
            ?? NSImage(size: area.size, flipped: false) { NSColor.gray.setFill(); $0.fill(); return true }
        pixelCache = (key, picture, area)
        return (picture, area)
    }

    // MARK: Page: the picture, its marks and an optional backdrop

    static let backdrops: [(name: String, colors: [NSColor])] = [
        ("Dusk", [NSColor(srgbRed: 0.36, green: 0.30, blue: 0.62, alpha: 1), NSColor(srgbRed: 0.93, green: 0.55, blue: 0.49, alpha: 1)]),
        ("Ocean", [NSColor(srgbRed: 0.07, green: 0.33, blue: 0.47, alpha: 1), NSColor(srgbRed: 0.35, green: 0.76, blue: 0.75, alpha: 1)]),
        ("Meadow", [NSColor(srgbRed: 0.18, green: 0.45, blue: 0.32, alpha: 1), NSColor(srgbRed: 0.76, green: 0.85, blue: 0.47, alpha: 1)]),
        ("Slate", [NSColor(srgbRed: 0.16, green: 0.19, blue: 0.24, alpha: 1), NSColor(srgbRed: 0.42, green: 0.48, blue: 0.56, alpha: 1)]),
        ("White", [.white, .white])]

    static func outer(_ crop: CGRect, _ backdrop: Int, _ scale: CGFloat) -> CGRect { backdrop < 0 ? crop : crop.insetBy(dx: -48 * scale, dy: -48 * scale) }
    func outer(_ crop: CGRect, _ backdrop: Int) -> CGRect { Self.outer(crop, backdrop, scale) }

    /// The current graphics context must be flipped and measured in image pixels.
    func drawPage(_ marks: [Annotation], crop: CGRect, backdrop: Int, hiding hidden: UUID? = nil) {
        guard backdrop >= 0, let ctx = NSGraphicsContext.current?.cgContext else { draw(marks, page: crop, hiding: hidden); return }
        NSGradient(colors: Self.backdrops[backdrop].colors)?.draw(in: outer(crop, backdrop), angle: 45)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -8 * scale), blur: 24 * scale, color: NSColor.black.withAlphaComponent(0.4).cgColor)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        let r = min(10 * scale, crop.width / 2, crop.height / 2)
        ctx.addPath(CGPath(roundedRect: crop, cornerWidth: r, cornerHeight: r, transform: nil)); ctx.clip()
        draw(marks, page: crop, hiding: hidden)
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    private func draw(_ marks: [Annotation], page: CGRect, hiding hidden: UUID?) {
        if !full.contains(page) { NSColor.white.setFill(); page.fill() }
        // Blur and spotlight go under every other mark, so arrows and labels stay sharp.
        drawBase(marks)
        drawSpotlights(marks.filter { $0.tool == .spotlight }, page: page)
        for m in marks where (![.blur, .spotlight, .image, .camera].contains(m.tool) || m.logo) && m.id != hidden {
            if m.tool == .magnifier { drawMagnifier(m, marks) } else { drawMark(m) }
        }
        // The camera sits on top of everything, as it does in the saved video.
        for m in marks where m.tool == .camera { drawCamera(m) }
    }

    private func turnContext(_ ctx: CGContext, _ m: Annotation) {
        guard m.angle != 0 else { return }
        let c = m.center(scale)
        ctx.translateBy(x: c.x, y: c.y); ctx.rotate(by: m.angle); ctx.translateBy(x: -c.x, y: -c.y)
    }

    private func drawPictures(_ images: [Annotation]) {
        paint(picture, in: full)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        for m in images {
            guard let i = m.image else { continue }
            ctx.saveGState()
            turnContext(ctx, m)
            paint(NSImage(cgImage: i, size: .zero), in: rectBetween(m.points[0], m.points[1]))
            ctx.restoreGState()
        }
    }

    private func drawBase(_ marks: [Annotation]) {
        let images = marks.filter { $0.tool == .image && !$0.logo }, blurs = marks.filter { $0.tool == .blur }
        drawPictures(images)
        guard !blurs.isEmpty, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let (hiddenPicture, area) = pixelated(images)
        for m in blurs {
            ctx.saveGState()
            ctx.clip(to: rectBetween(m.points[0], m.points[1]).integral)
            paint(hiddenPicture, in: area)
            ctx.restoreGState()
        }
    }

    /// Dims everything outside the spotlights.
    private func drawSpotlights(_ spots: [Annotation], page: CGRect) {
        guard !spots.isEmpty, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        ctx.fill(page)
        ctx.setBlendMode(.clear)
        for s in spots { ctx.fill(rectBetween(s.points[0], s.points[1])) }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    private func drawCamera(_ m: Annotation) {
        guard let ctx = NSGraphicsContext.current?.cgContext, m.points.count > 1 else { return }
        let r = rectBetween(m.points[0], m.points[1]), line = CameraLook.border(scale)
        guard r.width > 1, r.height > 1 else { return }
        ctx.saveGState()
        ctx.addPath(m.cameraShape.path(r)); ctx.clip()
        if let camera {
            paint(NSImage(cgImage: camera, size: .zero), in: CameraLook.fill(r, picture: CGSize(width: camera.width, height: camera.height)))
        } else { ctx.setFillColor(NSColor(white: 0.25, alpha: 1).cgColor); ctx.fill(r) }
        ctx.restoreGState()
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor); ctx.setLineWidth(line)
        ctx.addPath(m.cameraShape.path(r.insetBy(dx: line / 2, dy: line / 2))); ctx.strokePath()
        ctx.restoreGState()
    }

    /// Doubles what's under its center. Blurred parts are magnified as blurred.
    private func drawMagnifier(_ m: Annotation, _ marks: [Annotation]) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = rectBetween(m.points[0], m.points[1]), w = m.strokeWidth(scale)
        ctx.saveGState()
        ctx.addEllipse(in: r); ctx.clip()
        ctx.translateBy(x: r.midX, y: r.midY); ctx.scaleBy(x: 2, y: 2); ctx.translateBy(x: -r.midX, y: -r.midY)
        drawBase(marks)
        ctx.restoreGState()
        ctx.saveGState()
        ctx.setStrokeColor(m.color.cgColor); ctx.setLineWidth(w); ctx.strokeEllipse(in: r)
        ctx.restoreGState()
    }

    private func drawRuler(_ ctx: CGContext, _ m: Annotation, _ a: CGPoint, _ b: CGPoint) {
        let len = hypot(b.x - a.x, b.y - a.y)
        guard len > 0.5 else { return }
        let n = CGPoint(x: -(b.y - a.y) / len * 7 * scale, y: (b.x - a.x) / len * 7 * scale)
        ctx.setLineWidth(max(1.5, m.strokeWidth(scale) / scale / 2) * scale)
        ctx.strokeLineSegments(between: [a, b, CGPoint(x: a.x - n.x, y: a.y - n.y), CGPoint(x: a.x + n.x, y: a.y + n.y),
                                         CGPoint(x: b.x - n.x, y: b.y - n.y), CGPoint(x: b.x + n.x, y: b.y + n.y)])
        let label = "\(Int((len / scale).rounded())) px" as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12 * scale, weight: .semibold), .foregroundColor: NSColor.white]
        let size = label.size(withAttributes: attrs)
        let box = CGRect(x: (a.x + b.x - size.width) / 2, y: (a.y + b.y - size.height) / 2, width: size.width, height: size.height)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.85).cgColor)
        ctx.addPath(CGPath(roundedRect: box.insetBy(dx: -5 * scale, dy: -2 * scale), cornerWidth: 4 * scale, cornerHeight: 4 * scale, transform: nil))
        ctx.fillPath()
        label.draw(at: box.origin, withAttributes: attrs)
    }

    private func paint(_ img: NSImage, in r: CGRect) {
        img.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                 hints: [.interpolation: (quick ? NSImageInterpolation.low : .high).rawValue])
    }

    private func drawMark(_ m: Annotation) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let first = m.points.first, let last = m.points.last else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        turnContext(ctx, m)
        if m.logo, let i = m.image { paint(NSImage(cgImage: i, size: .zero), in: rectBetween(first, last)); return }
        let w = m.strokeWidth(scale)
        ctx.setStrokeColor(m.color.cgColor)
        ctx.setFillColor(m.color.cgColor)
        ctx.setLineWidth(w)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        switch m.tool {
        case .arrow: drawArrow(ctx, first, last, w)
        case .line: ctx.strokeLineSegments(between: [first, last])
        case .rect:
            let r = rectBetween(first, last), c = m.fill == .rounded ? min(10 * scale, r.width / 2, r.height / 2) : 0
            if m.fill != .solid { ctx.setLineJoin(m.fill == .rounded ? .round : .miter) }
            fillAndStroke(ctx, CGPath(roundedRect: r, cornerWidth: c, cornerHeight: c, transform: nil), m)
        case .oval: fillAndStroke(ctx, CGPath(ellipseIn: rectBetween(first, last), transform: nil), m)
        case .pen:
            ctx.addPath(smooth(m.points)); ctx.strokePath()
        case .highlighter:
            ctx.setBlendMode(.multiply)
            ctx.setStrokeColor(m.color.withAlphaComponent(0.45).cgColor)
            ctx.setLineWidth(w * 5)
            ctx.setLineCap(.butt)
            ctx.addPath(smooth(m.points)); ctx.strokePath()
        case .text:
            if m.look == .label {
                let r = m.box(scale), c = m.font(scale).pointSize * 0.25
                ctx.addPath(CGPath(roundedRect: r, cornerWidth: c, cornerHeight: c, transform: nil)); ctx.fillPath()
            } else if m.look == .outline {
                // The outline goes down first, so it only shows outside the letters.
                var edge = m.textAttributes(scale)
                edge[.strokeColor] = m.color.readable
                edge[.strokeWidth] = 18
                (m.text as NSString).draw(at: first, withAttributes: edge)
            }
            (m.text as NSString).draw(at: first, withAttributes: m.textAttributes(scale))
        case .counter:
            let b = m.bounds(scale)
            ctx.fillEllipse(in: b)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: b.width * 0.56, weight: .bold),
                .foregroundColor: m.color.readable]
            let s = "\(m.number)" as NSString, size = s.size(withAttributes: attrs)
            s.draw(at: CGPoint(x: b.midX - size.width / 2, y: b.midY - size.height / 2), withAttributes: attrs)
        case .ruler: drawRuler(ctx, m, first, last)
        case .splat:
            let r = rectBetween(first, last)
            guard r.width > 1, r.height > 1 else { break }
            let shapes = Splat.shapes(seed: m.number, in: r)
            // A soft shadow lifts it off the page, so a pale splat still shows on a white one.
            ctx.setShadow(offset: CGSize(width: 0, height: -1.5 * scale), blur: 4 * scale, color: NSColor.black.withAlphaComponent(0.3).cgColor)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            for s in shapes { ctx.addPath(s); ctx.fillPath() }
            // The sheen that makes it look wet: lighter toward the top left.
            if let body = shapes.first, let shine = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [NSColor.white.withAlphaComponent(0.6).cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1]) {
                ctx.addPath(body); ctx.clip()
                ctx.drawRadialGradient(shine, startCenter: CGPoint(x: r.minX + r.width * 0.36, y: r.minY + r.height * 0.32), startRadius: 0,
                                       endCenter: CGPoint(x: r.minX + r.width * 0.36, y: r.minY + r.height * 0.32), endRadius: min(r.width, r.height) * 0.22, options: [])
            }
            ctx.endTransparencyLayer()
        case .zoom:
            // Only a guide in the editor: in the saved video the picture moves in on this box instead.
            guard guides else { break }
            let r = CGRect(x: min(first.x, last.x), y: min(first.y, last.y), width: abs(last.x - first.x), height: abs(last.y - first.y))
            ctx.setLineWidth(2 * scale); ctx.setLineDash(phase: 0, lengths: [8 * scale, 5 * scale])
            ctx.setFillColor(m.color.withAlphaComponent(0.08).cgColor); ctx.fill(r); ctx.stroke(r)
            let tag = NSAttributedString(string: " Zoom in here ", attributes: [.font: NSFont.systemFont(ofSize: 12 * scale, weight: .semibold), .foregroundColor: NSColor.white, .backgroundColor: m.color])
            tag.draw(at: CGPoint(x: r.minX, y: r.minY - tag.size().height - 2 * scale))
        case .select, .crop, .blur, .spotlight, .magnifier, .image, .camera: break
        }
    }

    private func fillAndStroke(_ ctx: CGContext, _ path: CGPath, _ m: Annotation) {
        if m.fill == .tint || m.fill == .solid {
            ctx.setFillColor(m.color.withAlphaComponent(m.fill == .solid ? 1 : 0.25).cgColor)
            ctx.addPath(path); ctx.fillPath()
        }
        ctx.addPath(path); ctx.strokePath()
    }

    private func drawArrow(_ ctx: CGContext, _ a: CGPoint, _ b: CGPoint, _ w: CGFloat) {
        let len = hypot(b.x - a.x, b.y - a.y)
        guard len > 0.5 else { return }
        let head = min(w * 4.5, len * 0.6), u = CGPoint(x: (b.x - a.x) / len, y: (b.y - a.y) / len)
        func at(_ along: CGFloat, _ side: CGFloat) -> CGPoint {
            CGPoint(x: a.x + u.x * along - u.y * side, y: a.y + u.y * along + u.x * side)
        }
        let neck = len - head * 0.82
        ctx.addLines(between: [at(0, w * 0.22), at(neck, w * 0.62), at(len - head, head * 0.5), at(len, 0),
                               at(len - head, -head * 0.5), at(neck, -w * 0.62), at(0, -w * 0.22)])
        ctx.closePath()
        ctx.fillPath()
    }

    private func smooth(_ pts: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = pts.first else { return path }
        path.move(to: first)
        for (p, q) in zip(pts.dropFirst(), pts.dropFirst(2)) {
            path.addQuadCurve(to: CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2), control: p)
        }
        if let last = pts.last { path.addLine(to: last) }
        return path
    }

    private func bitmap(_ area: CGRect, _ body: () -> Void) -> CGImage? {
        let w = Int(area.width), h = Int(area.height)
        let rgb = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -area.minX, y: -area.minY)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        body()
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    func export(_ marks: [Annotation], crop: CGRect, backdrop: Int = -1) -> CGImage? {
        let g = guides; guides = false; defer { guides = g }
        return bitmap(outer(crop, backdrop).integral) { drawPage(marks, crop: crop, backdrop: backdrop) }
    }

    /// The color of one pixel of the original picture.
    func color(at p: CGPoint) -> NSColor? {
        let x = Int(p.x.rounded(.down)), y = Int(p.y.rounded(.down))
        guard full.contains(CGPoint(x: x, y: y)), let one = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        let ok = px.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1)); return true
        }
        return ok ? NSColor(srgbRed: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1) : nil
    }
}

extension CGImage {
    func resized(to size: CGSize) -> CGImage? {
        let w = Int(size.width), h = Int(size.height)
        if w == width, h == height { return self }
        guard w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        c.draw(self, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage()
    }
    /// On white, since JPEG can't be see-through at a window's rounded corners.
    func jpeg(scale: CGFloat) -> Data? {
        guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: width, height: height)
        c.setFillColor(gray: 1, alpha: 1); c.fill(all); c.draw(self, in: all)
        guard let flat = c.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: flat)
        rep.size = NSSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.92])
    }
    func png(scale: CGFloat) -> Data? {
        let rep = NSBitmapImageRep(cgImage: self)
        rep.size = NSSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale) // keeps Retina size when pasted
        return rep.representation(using: .png, properties: [:])
    }
}
extension NSColor {
    /// Black or white, whichever reads best on or around this color.
    var readable: NSColor {
        let c = usingColorSpace(.sRGB) ?? self
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.65 ? .black : .white
    }
    var hex: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
}

/// The text in a picture, top to bottom. Runs on this Mac only.
/// Reads text, the careful way if the Mac can. That way needs its neural engine, which now and then is busy or stuck; the simpler reader doesn't.
func read(_ image: CGImage, _ request: VNRecognizeTextRequest) throws {
    do { try VNImageRequestHandler(cgImage: image).perform([request]) } catch {
        request.recognitionLevel = .fast
        try VNImageRequestHandler(cgImage: image).perform([request])
    }
}
func recognizeText(in image: CGImage) throws -> String {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.automaticallyDetectsLanguage = true
    try read(image, request)
    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
}
