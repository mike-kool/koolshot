import AppKit
import SwiftUI

/// Under a screenshot: what just happened on the left, and Share, Cancel, Copy and Save at the bottom right.
/// Recordings have the same buttons in the same corner, in the timeline.
struct BottomBar: View {
    static let height: CGFloat = 58, wide: CGFloat = 128, narrow: CGFloat = 92, gap: CGFloat = 10, edge: CGFloat = 14
    /// Where the Share button is, measured from the bottom right corner, for the menu it opens.
    static func shareBox(in b: CGRect) -> CGRect {
        let s = Widths(b.width)
        return CGRect(x: b.maxX - edge - 2 * (s.wide + gap) - (s.cancel + gap) - s.share, y: b.minY + (height - 36) / 2, width: s.share, height: 36)
    }
    /// Smaller buttons, without their shortcuts, in a narrow window.
    struct Widths {
        let small: Bool, wide: CGFloat, cancel: CGFloat, share: CGFloat
        init(_ width: CGFloat) { small = width < 540; wide = small ? 84 : BottomBar.wide; cancel = small ? 72 : narrow; share = small ? 40 : narrow }
    }
    @ObservedObject var model: EditorModel
    @ObservedObject private var prefs = ToolbarPrefs.shared
    @Environment(\.colorScheme) private var scheme
    var body: some View { GeometryReader { g in row(Widths(g.size.width)) }.frame(height: Self.height) }
    private func row(_ s: Widths) -> some View {
        let t = prefs.theme, copied = model.status == "Copied"
        return HStack(spacing: Self.gap) {
            Text(copied ? "" : model.status).font(.callout).lineLimit(1).truncationMode(.middle).opacity(0.8)
            Spacer(minLength: 8)
            Button { model.onShare() } label: { face(s.small ? "" : "Share", "square.and.arrow.up", nil, width: s.share) }
                .buttonStyle(BarButton(fill: .clear, ink: t.ink))
                .help("Share with Messages, Mail, AirDrop and more").accessibilityLabel("Share")
            Button { model.onCancel() } label: { face("Cancel", nil, nil, width: s.cancel) }
                .buttonStyle(BarButton(fill: t.ink.opacity(0.07), ink: t.ink))
                .help("Close without saving (⌘W)").accessibilityLabel("Cancel")
            Button { model.onCopy() } label: { face(copied ? "Copied" : "Copy", copied ? "checkmark" : "doc.on.doc", copied || s.small ? nil : "⌘C", width: s.wide) }
                .buttonStyle(BarButton(fill: t.ink.opacity(0.14), ink: t.ink))
                .help("Copy to the clipboard, with any markup, to paste anywhere (⌘C)").accessibilityLabel(copied ? "Copied" : "Copy")
            Button { model.onSave() } label: { face("Save", "square.and.arrow.down", s.small ? nil : "⌘S", width: s.wide) }
                .buttonStyle(BarButton(fill: t.accent, ink: Color(nsColor: t.onAccent)))
                .help("Save with markup (⌘S)").accessibilityLabel("Save")
        }
        .padding(.horizontal, Self.edge)
        .frame(height: Self.height)
        .foregroundStyle(t.ink)
        .background(t.backdrop)
        .overlay(alignment: .top) { Rectangle().fill(t.ink.opacity(0.15)).frame(height: 1) }
        .environment(\.colorScheme, t.dark.map { $0 ? .dark : .light } ?? scheme)
    }
    private func face(_ title: String, _ symbol: String?, _ keys: String?, width: CGFloat) -> some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).font(.system(size: 13, weight: .semibold)) }
            if !title.isEmpty { Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1).fixedSize() }
            if let keys { Text(keys).font(.system(size: 11, weight: .medium)).opacity(0.75) }
        }.frame(width: width, height: 36)
    }
}

/// Keeps its color when the window isn't in front, unlike the Mac's own buttons.
private struct BarButton: ButtonStyle {
    let fill: Color, ink: Color
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        c.label.foregroundStyle(ink)
            .background(fill, in: shape)
            .overlay(shape.fill(ink.opacity(c.isPressed ? 0.22 : over ? 0.1 : 0)))
            .contentShape(shape).onHover { over = $0 }
    }
}

extension ToolbarTheme {
    /// Words on the accent color: white, or near black where white would be hard to read.
    var onAccent: NSColor {
        guard id != "classic", let c = NSColor(accent).usingColorSpace(.sRGB) else { return .white }
        func line(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let l = 0.2126 * line(c.redComponent) + 0.7152 * line(c.greenComponent) + 0.0722 * line(c.blueComponent)
        return 1.05 / (l + 0.05) >= 4.5 ? .white : NSColor(srgbRed: 0.03, green: 0.07, blue: 0.08, alpha: 1)
    }
}
