import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Saved pictures, such as a company logo, to put on a screenshot or across a whole recording.
/// They're kept in koolShot's own folder on this Mac, as many as you like.
@MainActor
final class Logos: ObservableObject {
    static var shared = Logos(folder: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("koolShot/logos"), defaults: Prefs.defaults)
    struct Item: Identifiable, Equatable { let name: String; let url: URL; var id: String { name } }
    let folder: URL
    private let defaults: UserDefaults
    @Published private(set) var items: [Item] = []
    private var pictures: [String: CGImage] = [:]

    init(folder: URL, defaults: UserDefaults) { self.folder = folder; self.defaults = defaults; reload() }
    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        items = files.filter { $0.pathExtension == "png" }.map { Item(name: $0.deletingPathExtension().lastPathComponent, url: $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        pictures = pictures.filter { k, _ in items.contains { $0.name == k } }
        if !always.isEmpty, !items.contains(where: { $0.name == always }) { always = "" }
    }
    func picture(_ name: String) -> CGImage? {
        if let p = pictures[name] { return p }
        guard let i = items.first(where: { $0.name == name }), let src = CGImageSourceCreateWithURL(i.url as CFURL, nil), let p = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        pictures[name] = p
        return p
    }
    /// Copies a picture in. A very large one is made smaller: a logo never needs more.
    @discardableResult func add(_ image: CGImage, named wanted: String) throws -> String {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var base = wanted.components(separatedBy: CharacterSet(charactersIn: "/:\\\0\n\r")).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        while base.hasPrefix(".") || base.hasPrefix(" ") { base.removeFirst() }
        if base.isEmpty { base = "Logo" }
        base = String(base.prefix(60))
        var name = base, n = 2
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent(name + ".png").path) { name = "\(base) \(n)"; n += 1 }
        let k = min(1, 1600 / CGFloat(max(image.width, image.height)))
        guard let small = image.resized(to: CGSize(width: max(1, (CGFloat(image.width) * k).rounded()), height: max(1, (CGFloat(image.height) * k).rounded()))), let data = small.png(scale: 1) else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: folder.appendingPathComponent(name + ".png"))
        reload()
        return name
    }
    @discardableResult func add(from url: URL) throws -> String {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "That file isn't a picture koolShot can read."])
        }
        return try add(image, named: url.deletingPathExtension().lastPathComponent)
    }
    func remove(_ name: String) {
        if let i = items.first(where: { $0.name == name }) { try? FileManager.default.removeItem(at: i.url) }
        reload()
    }
    /// Asks for pictures and adds them. Returns the names added.
    func choose() -> [String] {
        NSApp.activate(ignoringOtherApps: true)
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]; p.allowsMultipleSelection = true
        p.message = "Choose a logo, or any pictures you want to put on your captures"
        guard p.runModal() == .OK else { return [] }
        var added: [String] = [], failed: [String] = []
        for u in p.urls { if let n = try? add(from: u) { added.append(n) } else { failed.append(u.lastPathComponent) } }
        if !failed.isEmpty {
            let a = NSAlert()
            a.messageText = failed.count == 1 ? "“\(failed[0])” couldn't be added" : "\(failed.count) pictures couldn't be added"
            a.informativeText = "koolShot can use PNG, JPEG, TIFF, GIF, HEIC and most other pictures."
            a.runModal()
        }
        return added
    }

    /// The one that goes on every new capture by itself; empty for none.
    var always: String { get { defaults.string(forKey: "logoAlways") ?? "" } set { defaults.set(newValue, forKey: "logoAlways"); objectWillChange.send() } }
    /// Top left, top right, bottom left, bottom right.
    var corner: Int { get { min(max(defaults.object(forKey: "logoCorner") as? Int ?? 3, 0), 3) } set { defaults.set(newValue, forKey: "logoCorner"); objectWillChange.send() } }
    /// Small, medium or large: a share of the picture's width.
    var size: Int { get { min(max(defaults.object(forKey: "logoSize") as? Int ?? 1, 0), 2) } set { defaults.set(newValue, forKey: "logoSize"); objectWillChange.send() } }
    static let corners = ["Top left", "Top right", "Bottom left", "Bottom right"], sizes = ["Small", "Medium", "Large"]

    /// Where a logo starts out on a page: in the chosen corner, its shape kept.
    func box(for image: CGImage, in page: CGRect, scale: CGFloat) -> CGRect {
        let shape = CGFloat(image.height) / CGFloat(max(image.width, 1))
        var w = page.width * [0.10, 0.16, 0.24][size], h = w * shape
        // A tall logo is held to a share of the height instead.
        let tallest = page.height * [0.14, 0.22, 0.32][size]
        if h > tallest { h = tallest; w = h / max(shape, 0.01) }
        let gap = min(20 * scale, page.width * 0.03)
        let x = corner % 2 == 0 ? page.minX + gap : page.maxX - gap - w, y = corner < 2 ? page.minY + gap : page.maxY - gap - h
        return CGRect(x: x, y: y, width: w, height: h).integral
    }
}

extension EditorModel {
    /// The logos on this capture.
    var logoMarks: [Annotation] { state.marks.filter(\.logo) }
    private func logoMark(_ name: String) -> Annotation? {
        guard let image = Logos.shared.picture(name) else { return nil }
        let r = Logos.shared.box(for: image, in: state.crop, scale: scale)
        var m = Annotation(tool: .image, points: [r.origin, CGPoint(x: r.maxX, y: r.maxY)], color: .white, level: 1)
        m.image = image; m.logo = true; m.text = name
        return m
    }
    /// Puts a saved picture on the capture, in its corner, selected so it can be dragged anywhere or resized. On a recording it shows the whole time.
    @discardableResult func addLogo(_ name: String) -> Bool {
        guard let m = logoMark(name) else { return false }
        checkpoint()
        addWhole(m)
        tool = .select
        selected = m.id
        return true
    }
    /// For a fresh capture: the logo chosen in Settings, already there. It isn't a change to undo.
    func startLogo() {
        let name = Logos.shared.always
        guard !name.isEmpty, logoMarks.isEmpty, let m = logoMark(name) else { return }
        addWhole(m)
    }
    func removeLogos() {
        let ids = Set(logoMarks.map(\.id))
        guard !ids.isEmpty else { return }
        selection = ids
        deleteSelected()
    }
}

/// The Logos tab in Settings.
struct LogoSettings: View {
    @ObservedObject private var logos = Logos.shared
    var body: some View {
        Form {
            Section {
                if logos.items.isEmpty {
                    Text("No pictures yet. Add your logo, or any picture you want to put on your captures.").foregroundStyle(.secondary)
                }
                ForEach(logos.items) { i in
                    HStack(spacing: 12) {
                        if let p = logos.picture(i.name) {
                            Image(decorative: p, scale: 1).resizable().aspectRatio(contentMode: .fit).frame(width: 64, height: 36)
                                .background(RoundedRectangle(cornerRadius: 5).fill(Color.gray.opacity(0.25)))
                        }
                        Text(i.name).lineLimit(1)
                        Spacer()
                        Button { logos.remove(i.name) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Remove \(i.name)").accessibilityLabel("Remove \(i.name)")
                    }
                }
                Button("Add Pictures…") { _ = logos.choose() }
            } header: { Text("Your logos and pictures") } footer: {
                Text("In the editor, click the Logo button to put one on a screenshot or recording. Drag it anywhere, and drag a corner to make it bigger or smaller. On a recording it shows the whole time.")
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
            Section("On every new capture") {
                Picker("Add automatically", selection: Binding(get: { logos.always }, set: { logos.always = $0 })) {
                    Text("None").tag("")
                    ForEach(logos.items) { Text($0.name).tag($0.name) }
                }
                Picker("Where it starts", selection: Binding(get: { logos.corner }, set: { logos.corner = $0 })) {
                    ForEach(0..<4, id: \.self) { Text(Logos.corners[$0]).tag($0) }
                }
                Picker("Size", selection: Binding(get: { logos.size }, set: { logos.size = $0 })) {
                    ForEach(0..<3, id: \.self) { Text(Logos.sizes[$0]).tag($0) }
                }
            }
        }
    }
}
