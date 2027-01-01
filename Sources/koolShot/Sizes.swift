import AppKit
import SwiftUI

/// How big the finished picture or video is. Nothing is ever stretched.
/// With a width and a height, captures are also held to that shape, so a series all comes out the same.
struct OutputSize: Codable, Equatable, Hashable {
    var name = ""
    var percent: Double?
    /// In pixels. With both, a picture of another shape is made to fit inside.
    var width: Int?, height: Int?

    static let full = OutputSize()
    static let common = [(1920, 1080), (1280, 720), (1024, 768), (1080, 1080)].map { OutputSize(width: $0.0, height: $0.1) }
        + [1280, 800].map { OutputSize(width: $0) } + [75, 50, 25].map { OutputSize(percent: $0) }
    static let maxSide = 16384

    /// Nil unless it's a size that can be made.
    static func make(name: String, percent: String, width: String, height: String, byPercent: Bool) -> OutputSize? {
        let name = name.trimmingCharacters(in: .whitespaces)
        if byPercent {
            guard let p = Double(percent.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)), (1...400).contains(p) else { return nil }
            return OutputSize(name: name, percent: p)
        }
        func side(_ s: String) -> (ok: Bool, value: Int?) {
            let s = s.trimmingCharacters(in: .whitespaces)
            if s.isEmpty { return (true, nil) }
            guard let n = Int(s), (16...maxSide).contains(n) else { return (false, nil) }
            return (true, n)
        }
        let w = side(width), h = side(height)
        guard w.ok, h.ok, w.value != nil || h.value != nil else { return nil }
        return OutputSize(name: name, width: w.value, height: h.value)
    }

    var measure: String {
        if let percent { return percent.formatted(.number.precision(.fractionLength(0...1))) + "%" }
        switch (width, height) {
        case let (w?, h?): return "\(w)×\(h)"
        case let (w?, nil): return "\(w) wide"
        case let (nil, h?): return "\(h) high"
        default: return "Full Size"
        }
    }
    var title: String { name.isEmpty ? measure : "\(name) (\(measure))" }
    func sameSize(as o: OutputSize) -> Bool { percent == o.percent && width == o.width && height == o.height }

    /// The shape captures are held to, if this size has one.
    var shape: CGSize? { if let width, let height { CGSize(width: width, height: height) } else { nil } }

    func pixels(for s: CGSize) -> CGSize {
        guard s.width > 0, s.height > 0 else { return s }
        // A capture held to the shape can be a few pixels out from rounding. It should still come out exact.
        if let shape, abs(s.width * shape.height / shape.width - s.height) <= 4 { return shape }
        var k = 1.0
        if let percent { k = percent / 100 } else if width != nil || height != nil {
            k = min(width.map { CGFloat($0) / s.width } ?? .infinity, height.map { CGFloat($0) / s.height } ?? .infinity)
        }
        if k > 1 { k = max(1, min(k, CGFloat(Self.maxSide) / max(s.width, s.height))) }
        return CGSize(width: max(1, (s.width * k).rounded()), height: max(1, (s.height * k).rounded()))
    }
}

/// The sizes the user has saved.
@MainActor
final class SavedSizes: ObservableObject {
    static var shared = SavedSizes(.standard)
    private let defaults: UserDefaults
    @Published private(set) var list: [OutputSize]
    /// Used for every new capture until it's changed.
    @Published var current: OutputSize { didSet { defaults.set(try? JSONEncoder().encode(current), forKey: "currentSize") } }
    var all: [OutputSize] { [.full] + OutputSize.common + list }
    init(_ d: UserDefaults) {
        defaults = d
        list = d.data(forKey: "savedSizes").flatMap { try? JSONDecoder().decode([OutputSize].self, from: $0) } ?? []
        current = d.data(forKey: "currentSize").flatMap { try? JSONDecoder().decode(OutputSize.self, from: $0) } ?? .full
    }
    /// The next or previous size, going around at the ends.
    func step(_ by: Int) {
        let i = all.firstIndex(of: current) ?? 0
        current = all[(i + by + all.count) % all.count]
    }
    /// Saving the same size again just renames it.
    func add(_ s: OutputSize) {
        if let i = list.firstIndex(where: { $0.sameSize(as: s) }) { list[i] = s } else { list.append(s) }
        store()
    }
    func remove(_ s: OutputSize) { list.removeAll { $0 == s }; if current == s { current = .full }; store() }
    private func store() { defaults.set(try? JSONEncoder().encode(list), forKey: "savedSizes") }
}

/// The box from one corner to the pointer, held to a shape and kept inside the edges.
func rectBetween(_ a: CGPoint, _ b: CGPoint, shape: CGSize, in edges: CGRect) -> CGRect {
    let left = b.x < a.x, up = b.y < a.y, k = shape.width / shape.height
    let room = CGSize(width: left ? a.x - edges.minX : edges.maxX - a.x, height: up ? a.y - edges.minY : edges.maxY - a.y)
    let w = max(0, min(max(abs(b.x - a.x), abs(b.y - a.y) * k), room.width, room.height * k)), h = w / k
    return CGRect(x: left ? a.x - w : a.x, y: up ? a.y - h : a.y, width: w, height: h)
}
/// A box of this size around the pointer, made smaller if the screen is.
func boxed(_ shape: CGSize, around p: CGPoint, in edges: CGRect) -> CGRect {
    let k = min(1, edges.width / shape.width, edges.height / shape.height), w = shape.width * k, h = shape.height * k
    return CGRect(x: min(max(edges.minX, (p.x - w / 2).rounded()), edges.maxX - w), y: min(max(edges.minY, (p.y - h / 2).rounded()), edges.maxY - h), width: w, height: h)
}

struct SizeMenu: View {
    let model: EditorModel
    let page: CGSize
    let chosen: OutputSize
    @State private var adding = false

    var body: some View {
        let now = chosen.pixels(for: page)
        VStack(alignment: .leading, spacing: 0) {
            Menu {
                SizeItems(model: model, page: page, chosen: chosen, adding: $adding)
            } label: { Text("\(Int(now.width))×\(Int(now.height)) px").font(.system(size: 11, weight: .medium).monospacedDigit()) }
                .menuStyle(.borderlessButton).fixedSize()
            Text(chosen == .full ? "Full size" : chosen.name.isEmpty ? chosen.measure : chosen.name)
                .font(.system(size: 9)).foregroundStyle(chosen == .full ? Color.secondary : Color.accentColor).lineLimit(1)
        }
        .frame(width: 112, alignment: .leading)
        .help("Size of the finished picture. New captures use it too.").accessibilityLabel("Size")
        .popover(isPresented: $adding, arrowEdge: .bottom) {
            AddSize(page: page) { s in SavedSizes.shared.add(s); model.pick(size: s); adding = false }
        }
    }
}
struct SizeItems: View {
    let model: EditorModel
    let page: CGSize
    let chosen: OutputSize
    @Binding var adding: Bool
    @ObservedObject private var saved = SavedSizes.shared
    var body: some View {
        row(.full)
        Section("Common Sizes") { ForEach(OutputSize.common, id: \.self) { row($0) } }
        Section("My Sizes") {
            ForEach(saved.list, id: \.self) { row($0) }
            Button("Add My Own Size…") { adding = true }
            if !saved.list.isEmpty {
                Menu("Remove a Size") { ForEach(saved.list, id: \.self) { s in Button(s.title) { saved.remove(s) } } }
            }
        }
    }
    private func row(_ s: OutputSize) -> some View {
        let p = s.pixels(for: page)
        let result = "\(Int(p.width))×\(Int(p.height))"
        return Toggle(s.measure == result ? s.title : "\(s.title)  –  \(result)", isOn: Binding(get: { chosen == s }, set: { _ in model.pick(size: s) }))
    }
}

struct AddSize: View {
    var page: CGSize?
    let done: (OutputSize) -> Void
    @State private var name = ""
    @State private var byPercent = false
    @State private var percent = "50"
    @State private var width = ""
    @State private var height = ""

    var body: some View {
        let size = OutputSize.make(name: name, percent: percent, width: width, height: height, byPercent: byPercent)
        VStack(alignment: .leading, spacing: 12) {
            Text("Add My Own Size").font(.headline)
            Picker("", selection: $byPercent) { Text("Pixels").tag(false); Text("Percent").tag(true) }.pickerStyle(.segmented).labelsHidden()
            if byPercent {
                HStack { TextField("Percent", text: $percent).frame(width: 80); Text("%") }
            } else {
                HStack { TextField("Width", text: $width).frame(width: 80); Text("×"); TextField("Height", text: $height).frame(width: 80) }
                Text("With both, captures are held to that shape. Or fill in just one.").font(.caption).foregroundStyle(.secondary)
            }
            TextField("Name (optional)", text: $name)
            Text(size.map { guard let page else { return "Nothing is ever stretched." }; let p = $0.pixels(for: page); return "This one will be \(Int(p.width))×\(Int(p.height))" }
                 ?? (byPercent ? "Enter 1 to 400" : "Enter 16 to \(String(OutputSize.maxSide)) pixels"))
                .font(.caption).foregroundStyle(.secondary)
            HStack { Spacer(); Button("Save Size") { if let size { done(size) } }.keyboardShortcut(.defaultAction).disabled(size == nil) }
        }
        .textFieldStyle(.roundedBorder).padding(16).frame(width: 250)
    }
}
