import AppKit
import SwiftUI
import Combine

/// How the editor's toolbar looks. The first is the default, and matches koolshot.app.
struct ToolbarTheme: Identifiable, Equatable {
    let id: String, name: String, about: String
    /// The bar, top to bottom. Empty means the Mac's own bar.
    let bar: [Color]
    let ink: Color
    /// The chosen tool's button.
    let on: [Color], onInk: Color
    /// Save, and other strong buttons.
    let accent: Color
    /// 99 makes round buttons.
    let radius: CGFloat
    let glow: Bool
    /// Nil follows the Mac's light or dark setting.
    let dark: Bool?
    /// Around the picture.
    let canvas: NSColor?

    private static func c(_ hex: UInt32) -> Color { Color(nsColor: n(hex)) }
    private static func n(_ hex: UInt32) -> NSColor { NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }
    static let all: [ToolbarTheme] = [
        ToolbarTheme(id: "koolshot", name: "koolShot", about: "Deep teal with a yellow marker, like koolshot.app", bar: [c(0x10262A), c(0x081113)], ink: c(0xE8F1F1),
                     on: [c(0xFFD60A), c(0xFFC400)], onInk: c(0x081113), accent: c(0xFF5A3C), radius: 7, glow: false, dark: true, canvas: n(0x0B1719)),
        ToolbarTheme(id: "neon", name: "Neon", about: "Glowing round buttons on midnight purple", bar: [c(0x1A1033), c(0x07060F)], ink: c(0xCFD6FF),
                     on: [c(0xFF2BD6), c(0x21D4FD)], onInk: .white, accent: c(0xFF2BD6), radius: 99, glow: true, dark: true, canvas: n(0x0A0714)),
        ToolbarTheme(id: "sunset", name: "Sunset", about: "A warm sweep from coral to violet", bar: [c(0xFF6A3D), c(0x8A2BE2)], ink: .white,
                     on: [.white, c(0xFFE9DD)], onInk: c(0xD63A1E), accent: c(0x2B1055), radius: 99, glow: false, dark: true, canvas: n(0x1B1024)),
        ToolbarTheme(id: "aurora", name: "Aurora", about: "Green and blue light over a night sky", bar: [c(0x0F3D3E), c(0x112A46)], ink: c(0xDDFBF1),
                     on: [c(0x4FD1C5), c(0x38BDF8)], onInk: c(0x062022), accent: c(0x4FD1C5), radius: 10, glow: true, dark: true, canvas: n(0x0A1A24)),
        ToolbarTheme(id: "paper", name: "Paper", about: "Light and calm, with an ink-blue pen", bar: [c(0xFBF8F1), c(0xF1ECDF)], ink: c(0x2B2B33),
                     on: [c(0x2F5BEA), c(0x1E40C8)], onInk: .white, accent: c(0x2F5BEA), radius: 5, glow: false, dark: false, canvas: n(0xE7E2D5)),
        ToolbarTheme(id: "classic", name: "Classic", about: "The plain Mac look, light or dark with your Mac", bar: [], ink: .primary,
                     on: [.accentColor, .accentColor], onInk: .white, accent: .accentColor, radius: 6, glow: false, dark: nil, canvas: nil),
    ]
    static let standard = all[0]

    /// The same look for the pointer that chooses an area: a dark edge, a light body and a bright accent, so it shows on any screen.
    /// `line` is the box around the area: the color of the chosen tool's button, or the nearest that shows on any screen.
    struct Pointer: Equatable { let edge: NSColor, body: NSColor, accent: NSColor, line: NSColor }
    var pointer: Pointer {
        switch id {
        case "neon": Pointer(edge: Self.n(0x14062B), body: Self.n(0x7DE9FF), accent: Self.n(0xFF2BD6), line: Self.n(0xFF2BD6))
        case "sunset": Pointer(edge: Self.n(0x2B1055), body: Self.n(0xFFE9DD), accent: Self.n(0xFF6A3D), line: Self.n(0xFF8A4C))
        case "aurora": Pointer(edge: Self.n(0x062B33), body: Self.n(0xDDFBF1), accent: Self.n(0x1FB5C9), line: Self.n(0x4FD1C5))
        case "paper": Pointer(edge: Self.n(0x2B2B33), body: Self.n(0xFBF8F1), accent: Self.n(0x2F5BEA), line: Self.n(0x4C78FF))
        case "classic": Pointer(edge: .black, body: .white, accent: NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue, line: .white)
        default: Pointer(edge: Self.n(0x0D2930), body: .white, accent: Self.n(0xFF593D), line: Self.n(0xFFD60A))
        }
    }
}

/// Which toolbar someone chose: its look, its size, and which tools show, in what order.
@MainActor
final class ToolbarPrefs: ObservableObject {
    static var shared = ToolbarPrefs(Prefs.defaults)
    private let defaults: UserDefaults
    init(_ defaults: UserDefaults) { self.defaults = defaults }

    static let sizes = ["Compact", "Regular", "Large"]
    /// Sets of tools to start from. The first is the default: everything.
    static let presets: [(name: String, tools: [Tool])] = [
        ("Everything", Tool.buttons),
        ("Essentials", [.select, .crop, .arrow, .rect, .text, .counter, .highlighter, .blur]),
        ("Bug reports", [.select, .crop, .arrow, .rect, .text, .counter, .blur, .spotlight, .magnifier, .ruler]),
        ("Tutorials", [.select, .crop, .arrow, .line, .rect, .oval, .text, .counter, .highlighter, .spotlight, .zoom]),
        ("Sketching", [.select, .pen, .highlighter, .arrow, .line, .rect, .oval, .text, .splat]),
    ]
    var theme: ToolbarTheme {
        get { ToolbarTheme.all.first { $0.id == defaults.string(forKey: "toolbarTheme") } ?? ToolbarTheme.standard }
        set { defaults.set(newValue.id, forKey: "toolbarTheme"); objectWillChange.send() }
    }
    var size: Int {
        get { min(max(defaults.object(forKey: "toolbarSize") as? Int ?? 1, 0), 2) }
        set { defaults.set(newValue, forKey: "toolbarSize"); objectWillChange.send() }
    }
    /// Every tool, in the order chosen. Tools added in a later version go at the end.
    var order: [Tool] {
        get {
            let saved = (defaults.stringArray(forKey: "toolbarOrder") ?? []).compactMap(Tool.init(rawValue:)).filter(Tool.buttons.contains)
            var seen = Set<Tool>(), out: [Tool] = []
            for t in saved + Tool.buttons where seen.insert(t).inserted { out.append(t) }
            return out
        }
        set { defaults.set(newValue.map(\.rawValue), forKey: "toolbarOrder"); objectWillChange.send() }
    }
    /// The pointer can't be hidden: without it nothing could be moved.
    var hidden: Set<Tool> {
        get { Set((defaults.stringArray(forKey: "toolbarHidden") ?? []).compactMap(Tool.init(rawValue:))).subtracting([.select]) }
        set { defaults.set(newValue.subtracting([.select]).map(\.rawValue).sorted(), forKey: "toolbarHidden"); objectWillChange.send() }
    }
    /// The tools to show. Zooming in is for recordings.
    func tools(video: Bool) -> [Tool] { order.filter { !hidden.contains($0) && ($0 != .zoom || video) } }
    func use(_ preset: Int) {
        let p = Self.presets[preset].tools
        order = p + Tool.buttons.filter { !p.contains($0) }
        hidden = Set(Tool.buttons).subtracting(p)
    }
    /// Which preset matches what's showing, if one does.
    var preset: Int? { Self.presets.firstIndex { Set($0.tools) == Set(order).subtracting(hidden) && Array(order.prefix($0.tools.count)) == $0.tools } }
    func reset() {
        for k in ["toolbarTheme", "toolbarSize", "toolbarOrder", "toolbarHidden"] { defaults.removeObject(forKey: k) }
        objectWillChange.send()
    }
    var isStandard: Bool { theme == ToolbarTheme.standard && size == 1 && hidden.isEmpty && order == Tool.buttons }

    var iconSize: CGFloat { [12.5, 14, 16][size] }
    var button: CGSize { [CGSize(width: 26, height: 25), CGSize(width: 30, height: 28), CGSize(width: 33, height: 31)][size] }
}

extension ToolbarTheme {
    /// The bar behind the buttons.
    @ViewBuilder var backdrop: some View {
        if bar.isEmpty { Rectangle().fill(.bar) } else { LinearGradient(colors: bar, startPoint: .top, endPoint: .bottom) }
    }
    /// One toolbar button's face.
    @MainActor func face(_ symbol: String, on chosen: Bool, prefs: ToolbarPrefs) -> some View {
        let r = min(radius, prefs.button.height / 2)
        return Image(systemName: symbol).font(.system(size: prefs.iconSize, weight: .medium))
            .frame(width: radius >= 99 ? prefs.button.height : prefs.button.width, height: prefs.button.height)
            .foregroundStyle(chosen ? onInk : ink)
            .background(chosen ? AnyShapeStyle(LinearGradient(colors: on, startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(Color.clear), in: RoundedRectangle(cornerRadius: r, style: .continuous))
            .shadow(color: chosen && glow ? on[0].opacity(0.75) : .clear, radius: 7)
            .frame(width: prefs.button.width, height: prefs.button.height)
            .contentShape(Rectangle())
    }
}

/// A small picture of a theme, to choose it by.
struct ThemeSwatch: View {
    /// Swatches are always drawn small, whatever size the real toolbar is.
    @MainActor static let small: ToolbarPrefs = { let p = ToolbarPrefs(UserDefaults(suiteName: "koolShot.swatch") ?? .standard); p.size = 0; return p }()
    let theme: ToolbarTheme, chosen: Bool
    @ObservedObject var prefs: ToolbarPrefs
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 3) {
                ForEach(Array(["cursorarrow", "arrow.up.right", "rectangle", "textformat"].enumerated()), id: \.offset) { i, s in
                    theme.face(s, on: i == 1, prefs: ThemeSwatch.small)
                }
            }
            .frame(height: 38).frame(maxWidth: .infinity)
            .background(theme.backdrop).clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(chosen ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: chosen ? 2.5 : 1))
            .environment(\.colorScheme, theme.dark == false ? .light : theme.dark == true ? .dark : .light)
            HStack(spacing: 4) {
                Text(theme.name).font(.system(size: 12, weight: .semibold))
                if theme == ToolbarTheme.standard { Text("Default").font(.system(size: 9.5, weight: .bold)).padding(.horizontal, 5).padding(.vertical, 1.5).background(Capsule().fill(Color.primary.opacity(0.12))) }
                if chosen { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor).font(.system(size: 11)) }
            }
        }
    }
}

/// The Toolbar tab in Settings.
struct ToolbarSettings: View {
    @ObservedObject private var prefs = ToolbarPrefs.shared
    private func move(_ i: Int, by d: Int) { var o = prefs.order; guard o.indices.contains(i + d) else { return }; o.swapAt(i, i + d); prefs.order = o }
    var body: some View {
        Form {
            Section {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                    ForEach(ToolbarTheme.all) { t in
                        Button { prefs.theme = t } label: { ThemeSwatch(theme: t, chosen: prefs.theme == t, prefs: prefs) }
                            .buttonStyle(.plain).help(t.about).accessibilityLabel("\(t.name): \(t.about)").accessibilityAddTraits(prefs.theme == t ? .isSelected : [])
                    }
                }.padding(.vertical, 4)
                Picker("Button size", selection: Binding(get: { prefs.size }, set: { prefs.size = $0 })) {
                    ForEach(0..<3, id: \.self) { Text(ToolbarPrefs.sizes[$0]).tag($0) }
                }.pickerStyle(.segmented)
            } header: { Text("Look") } footer: {
                Text(prefs.theme.about + ". The whole editor follows it, and so do the colors of the pointer for choosing an area. It changes right away in any open editor.").multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                Picker("Start from", selection: Binding(get: { prefs.preset ?? -1 }, set: { if $0 >= 0 { prefs.use($0) } })) {
                    if prefs.preset == nil { Text("My own").tag(-1) }
                    ForEach(ToolbarPrefs.presets.indices, id: \.self) { Text(ToolbarPrefs.presets[$0].name + ($0 == 0 ? " (default)" : "")).tag($0) }
                }
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(prefs.order.enumerated()), id: \.element) { i, t in
                            HStack(spacing: 10) {
                                Image(systemName: t.symbol).frame(width: 22)
                                Text(t.title + (t == .zoom ? " (recordings)" : ""))
                                Spacer()
                                Text(t.key.uppercased()).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).frame(width: 16)
                                Button { move(i, by: -1) } label: { Image(systemName: "chevron.up") }.disabled(i == 0).help("Move \(t.title) earlier").accessibilityLabel("Move \(t.title) earlier")
                                Button { move(i, by: 1) } label: { Image(systemName: "chevron.down") }.disabled(i == prefs.order.count - 1).help("Move \(t.title) later").accessibilityLabel("Move \(t.title) later")
                                Toggle("Show \(t.title)", isOn: Binding(get: { !prefs.hidden.contains(t) }, set: { on in var h = prefs.hidden; if on { h.remove(t) } else { h.insert(t) }; prefs.hidden = h }))
                                    .labelsHidden().toggleStyle(.switch).controlSize(.mini).disabled(t == .select)
                            }
                            .buttonStyle(.borderless).padding(.horizontal, 10).frame(height: 30)
                            .opacity(prefs.hidden.contains(t) ? 0.5 : 1)
                            .background(i % 2 == 0 ? Color.clear : Color.primary.opacity(0.04))
                        }
                    }
                }
                .frame(height: 250).background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor).opacity(0.6)))
            } header: { Text("Tools") } footer: {
                HStack(alignment: .top) {
                    Text("Switch a tool off to hide it, and use the arrows to move it. A hidden tool still works from its letter key.").multilineTextAlignment(.leading)
                    Spacer()
                    Button("Reset to Default") { prefs.reset() }.disabled(prefs.isStandard)
                }
            }
        }
    }
}
