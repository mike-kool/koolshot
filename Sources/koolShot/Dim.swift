import AppKit
import SwiftUI

/// Darkens everything that isn't being captured, so the chosen area stands out in its own colors.
@MainActor
enum Dim {
    static let key = "areaDimming", standard = 65.0, most = 90.0
    /// How dark it goes once there's an area, from 0 to 1. A choice in Settings, kept as a percentage.
    static var chosen: CGFloat { CGFloat(min(max(Prefs.defaults.object(forKey: key) as? Double ?? standard, 0), most)) / 100 }
    /// Before an area is drawn: enough to show that koolShot is waiting, and always lighter.
    static var waiting: CGFloat { min(0.3, chosen * 0.5) }
}

/// The same darkening around an area to record, while it waits for the Record button. One covers each screen.
/// Clicks go straight through it, and it's gone before recording starts.
final class DimPanel: NSPanel {
    private let shade = CAShapeLayer()
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        Recorder.dress(self)
        ignoresMouseEvents = true
        animationBehavior = .none
        let v = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        v.wantsLayer = true
        shade.fillRule = .evenOdd
        shade.fillColor = NSColor.black.withAlphaComponent(Dim.chosen).cgColor
        shade.frame = v.bounds
        v.layer?.addSublayer(shade)
        contentView = v
        setFrame(screen.frame, display: false)
    }
    /// Leaves the area clear. It's in screen coordinates, and on another screen nothing is left clear.
    func show(around up: CGRect) {
        hole = up.offsetBy(dx: -frame.minX, dy: -frame.minY).intersection(CGRect(origin: .zero, size: frame.size))
        let p = CGMutablePath(); p.addRect(CGRect(origin: .zero, size: frame.size)); if !hole.isNull, !hole.isEmpty { p.addRect(hole) }
        CATransaction.begin(); CATransaction.setDisableActions(true); shade.path = p; CATransaction.commit()
    }
    private(set) var hole = CGRect.null
}

/// The part of Settings that says how dark it goes, with a picture of it.
struct DimSettings: View {
    @AppStorage(Dim.key, store: Prefs.defaults) private var percent = Dim.standard
    @AppStorage(AreaOutline.key, store: Prefs.defaults) private var chaser = true
    @ObservedObject private var toolbar = ToolbarPrefs.shared
    var body: some View {
        Section {
            HStack(spacing: 14) {
                Slider(value: Binding(get: { min(max(percent, 0), Dim.most) }, set: { percent = ($0 / 5).rounded() * 5 }), in: 0...Dim.most) { Text("Dimming") } minimumValueLabel: { Image(systemName: "sun.max") } maximumValueLabel: { Image(systemName: "moon.fill") }
                    .accessibilityValue("\(Int(percent)) percent")
                Text("\(Int(percent))%").monospacedDigit().frame(width: 40, alignment: .trailing)
            }
            Toggle("Moving light around the outline", isOn: $chaser)
            HStack {
                picture
                Spacer()
                Button("Use \(Int(Dim.standard))%") { percent = Dim.standard }.disabled(percent == Dim.standard)
            }
        } header: { Text("Chosen area") } footer: {
            Text(percent == 0 ? "The rest of the screen isn't darkened. The area still has its outline." : "The area you choose keeps its own colors, and everything around it goes this dark. The dimming and the outline are never in the screenshot or recording.").font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    /// A little screen with an area chosen in the middle.
    private var picture: some View {
        let size = CGSize(width: 220, height: 104), area = CGRect(x: 62, y: 24, width: 96, height: 56)
        return Canvas { g, z in
            g.fill(Path(CGRect(origin: .zero, size: z)), with: .linearGradient(Gradient(colors: [Color(red: 0.36, green: 0.66, blue: 0.95), Color(red: 0.98, green: 0.72, blue: 0.5)]), startPoint: .zero, endPoint: CGPoint(x: z.width, y: z.height)))
            let page = CGRect(x: 18, y: 14, width: 184, height: 78)
            g.fill(Path(roundedRect: page, cornerRadius: 6), with: .color(.white))
            for i in 0..<6 { g.fill(Path(roundedRect: CGRect(x: 28, y: 24 + CGFloat(i) * 11, width: [150, 120, 160, 90, 140, 110][i], height: 5), cornerRadius: 2), with: .color(i == 0 ? .orange : Color(white: 0.55))) }
            var around = Path(CGRect(origin: .zero, size: z)); around.addRect(area)
            g.fill(around, with: .color(.black.opacity(percent / 100)), style: FillStyle(eoFill: true))
        }.overlay { OutlinePicture(area: CGRect(x: area.minX, y: size.height - area.maxY, width: area.width, height: area.height), moves: chaser, colors: toolbar.theme.pointer) }
        .frame(width: size.width, height: size.height).clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
    }
}
