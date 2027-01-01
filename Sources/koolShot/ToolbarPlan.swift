import SwiftUI

/// Everything in the toolbar besides the drawing tools.
enum ToolbarItem { case copyFrame, pin, dragOut, addCapture, paste, logo, backdrop, readText, redact, colorReadout, size, zoom
    case colors, sizes, looks, fills, camera, project, narrate, help, layers, settings, share }

/// What fits in the toolbar at a given width, and what goes in the menu at the end of each row.
@MainActor
struct ToolbarPlan {
    private(set) var tools: [Tool] = [], toolsOut: [Tool] = []
    private(set) var top: Set<ToolbarItem> = [], topOut: Set<ToolbarItem> = []
    private(set) var low: Set<ToolbarItem> = [], lowOut: Set<ToolbarItem> = []
    var topSpills: Bool { !toolsOut.isEmpty || !topOut.isEmpty }
    var lowSpills: Bool { !lowOut.isEmpty }
    private static let edges: CGFloat = 24, gap: CGFloat = 17, rule: CGFloat = 21

    init(model: EditorModel, prefs: ToolbarPrefs, width: CGFloat) {
        let all = prefs.tools(video: model.clip != nil), b = prefs.button.width
        // Most wanted first. What's at the end goes into the menu first, and the tools go last of all.
        let wantTop = Self.topItems(model, b), wantLow = Self.lowItems(model, b)
        var room = width - Self.topFixed - CGFloat(all.count) * (b + 2)
        let spills = room < wantTop.reduce(0) { $0 + $1.1 }
        if spills { room -= b + 2 }
        for (i, w) in wantTop { if topOut.isEmpty, w <= room { top.insert(i); room -= w } else { topOut.insert(i) } }
        let fit = spills ? max(1, min(all.count, Int((width - Self.topFixed - b - 2) / (b + 2)))) : all.count
        tools = Array(all.prefix(top.isEmpty ? fit : all.count)); toolsOut = Array(all.dropFirst(tools.count))
        // Dragging out can't be done from a menu, so a menu isn't shown for it alone.
        topOut.remove(.dragOut)

        var left = width - Self.lowFixed
        if left < wantLow.reduce(0, { $0 + $1.1 }) { left -= b + 10 }
        for (i, w) in wantLow { if lowOut.isEmpty, w <= left { low.insert(i); left -= w } else { lowOut.insert(i) } }
    }
    /// The edges, and the space that pushes the rest to the right.
    private static let topFixed = edges + 14
    /// The edges, undo and redo, the space between, and a message's place.
    private static let lowFixed = edges + 76

    private static func topItems(_ m: EditorModel, _ b: CGFloat) -> [(ToolbarItem, CGFloat)] {
        let k = b + 2, video = m.clip != nil
        return [(.pin, k + gap)] + (video ? [(.copyFrame, k)] : [(.dragOut, 32)]) + [(.paste, k + gap)] + (video ? [] : [(.addCapture, k)])
            + [(.zoom, 76), (.logo, 34), (.backdrop, 42), (.readText, k), (.redact, k), (.size, 124), (.colorReadout, 94)]
    }
    private static func lowItems(_ m: EditorModel, _ b: CGFloat) -> [(ToolbarItem, CGFloat)] {
        func row(_ n: Int) -> CGFloat { CGFloat(n) * 28 - 2 + rule }
        let k = b + 10, video = m.clip != nil
        return [(.colors, CGFloat(EditorModel.palette.count) * 27 - 5 + rule), (.sizes, row(3))] + (video ? [(.share, k)] : []) + [(.layers, k)]
            + (video && NarrationPrefs.on ? [(.narrate, k)] : []) + [(.looks, row(TextLook.allCases.count)), (.fills, row(Fill.allCases.count))]
            + (m.clip?.camera != nil ? [(.camera, row(CameraShape.allCases.count + 1))] : []) + [(.settings, k), (.project, k), (.help, k)]
    }
}
