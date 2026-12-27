import AppKit
import SwiftUI

/// The pointers to choose from for selecting what to capture. Each has one exact spot, and that is where the area's corner goes.
enum AreaPointer: String, CaseIterable, Identifiable {
    case k, crosshair, target, viewfinder, corner, arrow, bright, classic
    var id: String { rawValue }
    private var n: Int { Self.allCases.firstIndex(of: self)! }
    var title: String { ["koolShot K", "Crosshair", "Target", "Viewfinder", "Corner", "Arrow", "Big and Bright", "Classic"][n] }
    var about: String {
        ["The logo's arrow points at the exact spot.", "Thin and exact, for lining up edges.", "A ring and a dot, easy to follow.", "Camera corners around a small cross.",
         "Sits just outside the area and turns to match the corner you're dragging.", "A familiar pointer with a colored tip.", "Larger and bolder, easy to find on any screen.", "A plain dark cross with a light edge."][n]
    }
    static let key = "areaPointer"
    @MainActor static var chosen: AreaPointer { AreaPointer(rawValue: Prefs.defaults.string(forKey: key) ?? "") ?? .k }
    /// The chosen one as a pointer. `at` is the corner of the area it's on, which only the Corner pointer shows.
    @MainActor static func now(at corner: Grip = .topLeft) -> NSCursor { chosen.cursor(at: corner) }
    @MainActor private static var made: [String: NSCursor] = [:]
    @MainActor func cursor(at corner: Grip = .topLeft) -> NSCursor {
        let theme = ToolbarPrefs.shared.theme, colors = theme.pointer
        let name = "\(rawValue) \(theme.id) \(colors.accent)" + (self == .corner ? " \(corner)" : "")
        if let c = Self.made[name] { return c }
        let c = NSCursor(image: image(at: corner, colors: colors), hotSpot: spot(at: corner))
        Self.made[name] = c
        return c
    }

    var size: CGFloat { self == .bright ? 56 : self == .k ? KCursor.size : 32 }
    /// The exact spot, from the picture's top left.
    func spot(at corner: Grip = .topLeft) -> CGPoint {
        switch self {
        case .k: KCursor.tip
        case .arrow: CGPoint(x: 5, y: 4)
        case .corner: CGPoint(x: corner.dx > 0 ? 24 : 8, y: corner.dy > 0 ? 24 : 8)
        default: CGPoint(x: size / 2, y: size / 2)
        }
    }
    @MainActor func image(at corner: Grip = .topLeft, scale: CGFloat = 1, colors: ToolbarTheme.Pointer? = nil) -> NSImage {
        let colors = colors ?? ToolbarPrefs.shared.theme.pointer
        if self == .k { return KCursor.image(size: size * scale, colors: colors) }
        return NSImage(size: NSSize(width: size * scale, height: size * scale), flipped: true) { _ in
            let t = NSAffineTransform(); t.scale(by: scale); t.concat()
            self.draw(corner, colors)
            return true
        }
    }

    private func draw(_ corner: Grip, _ colors: ToolbarTheme.Pointer) {
        let dark = colors.edge, body = colors.body, red = colors.accent
        let c = size / 2, mid = CGPoint(x: c, y: c)
        /// Every line has an edge of the opposite shade under it, so it shows on any background.
        func line(_ color: NSColor, _ width: CGFloat, edge: CGFloat = 1, edging: NSColor? = nil, join: NSBezierPath.LineJoinStyle = .round, _ build: (NSBezierPath) -> Void) {
            for (col, w) in [(edging ?? dark, width + edge * 2), (color, width)] {
                let p = NSBezierPath(); p.lineWidth = w; p.lineCapStyle = .round; p.lineJoinStyle = join; build(p); col.setStroke(); p.stroke()
            }
        }
        func dot(_ r: CGFloat, _ color: NSColor, edge: CGFloat = 1) {
            for (col, r) in [(dark, r + edge), (color, r)] { col.setFill(); NSBezierPath(ovalIn: NSRect(x: mid.x - r, y: mid.y - r, width: 2 * r, height: 2 * r)).fill() }
        }
        func arms(_ p: NSBezierPath, _ from: CGFloat, _ to: CGFloat) {
            for (x, y) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1)] { p.move(to: NSPoint(x: c + x * from, y: c + y * from)); p.line(to: NSPoint(x: c + x * to, y: c + y * to)) }
        }
        switch self {
        case .k: break
        case .crosshair: line(body, 1.2) { arms($0, 4, 14) }; dot(1.1, red, edge: 0.9)
        case .target:
            line(body, 1.8) { $0.appendOval(in: NSRect(x: 7.5, y: 7.5, width: 17, height: 17)) }
            line(body, 1.8) { arms($0, 8.5, 13.5) }
            dot(1.8, red)
        case .viewfinder:
            line(body, 2.2) { p in
                for (x, y) in [(1.0, 1.0), (-1, 1), (1, -1), (-1, -1)] { p.move(to: NSPoint(x: c + x * 5.5, y: c + y * 12)); p.line(to: NSPoint(x: c + x * 12, y: c + y * 12)); p.line(to: NSPoint(x: c + x * 12, y: c + y * 5.5)) }
            }
            line(red, 1.6) { arms($0, 0, 3.6) }
        case .corner:
            // Wholly outside the area: its inner edges are the area's own edges, so the first pixel inside is never covered.
            let s = spot(at: corner), h: CGFloat = corner.dx > 0 ? -1 : 1, v: CGFloat = corner.dy > 0 ? -1 : 1, off: CGFloat = 2.3
            line(red, 2.6, join: .miter) { p in
                p.move(to: NSPoint(x: s.x - h * off, y: s.y + v * 19)); p.line(to: NSPoint(x: s.x - h * off, y: s.y - v * off)); p.line(to: NSPoint(x: s.x + h * 19, y: s.y - v * off))
            }
        case .arrow:
            func shape(_ p: NSBezierPath) { p.move(to: NSPoint(x: 5, y: 4)); for q in [(5.0, 25.0), (10.3, 20.2), (13.8, 28), (17.6, 26.3), (14.1, 18.7), (21.2, 18.2)] { p.line(to: NSPoint(x: q.0, y: q.1)) }; p.close() }
            line(dark, 1.6, edge: 0.3, shape)
            let p = NSBezierPath(); shape(p); body.setFill(); p.fill()
            NSGraphicsContext.saveGraphicsState(); p.addClip(); red.setFill(); NSBezierPath(rect: NSRect(x: 0, y: 0, width: 32, height: 12.5)).fill(); NSGraphicsContext.restoreGraphicsState()
        case .bright: line(red, 4, edge: 3.6) { arms($0, 8, 21.8) }; line(red, 4, edge: 2, edging: body) { arms($0, 8, 21.8) }; dot(2.4, red, edge: 1.6)
        case .classic: line(dark, 1.4, edge: 1.2, edging: body) { arms($0, 0, 9) }
        }
    }
}

/// The part of Settings that chooses the pointer, each shown at its real size on light and dark.
struct PointerSettings: View {
    @AppStorage(AreaPointer.key, store: Prefs.defaults) private var chosen = AreaPointer.k.rawValue
    @ObservedObject private var toolbar = ToolbarPrefs.shared
    private var now: AreaPointer { AreaPointer(rawValue: chosen) ?? .k }
    var body: some View {
        Section {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 12) {
                ForEach(AreaPointer.allCases) { p in
                    let mine = p == now
                    Button { chosen = p.rawValue } label: {
                        VStack(spacing: 5) {
                            HStack(spacing: 0) {
                                ForEach([Color.white, Color(white: 0.13)], id: \.self) { back in
                                    ZStack { back; Image(nsImage: p.image(colors: toolbar.theme.pointer)) }
                                }
                            }
                            .frame(height: 62).clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(mine ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: mine ? 2.5 : 1))
                            Text(p.title).font(.system(size: 11.5, weight: mine ? .semibold : .regular)).lineLimit(1)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(p.about).accessibilityLabel("\(p.title): \(p.about)").accessibilityAddTraits(mine ? .isSelected : [])
                }
            }.padding(.vertical, 4)
        } header: { Text("Pointer for choosing an area") } footer: {
            Text(now.about + (now == .k ? " This is the default." : "") + " It's only used while you choose what to capture or record, and its colors match the toolbar's look (\(toolbar.theme.name)).").font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
