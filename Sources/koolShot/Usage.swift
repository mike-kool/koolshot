import AppKit
import SwiftUI

/// What a script service says one request used.
struct Tokens: Codable, Equatable {
    var read = 0, written = 0
    var all: Int { read + written }
    static func + (a: Tokens, b: Tokens) -> Tokens { Tokens(read: a.read + b.read, written: a.written + b.written) }
    var text: String { "\(all.formatted()) tokens (\(read.formatted()) read, \(written.formatted()) written)" }
    /// The count in a service's own answer, whichever service it was. Nil if it didn't say.
    init?(in data: Data, _ kind: NarrationPrefs.Provider.Kind) {
        guard let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let u = top[kind == .gemini ? "usageMetadata" : "usage"] as? [String: Any] else { return nil }
        func sum(_ names: String...) -> Int { names.reduce(0) { $0 + ((u[$1] as? NSNumber)?.intValue ?? 0) } }
        switch kind {
        case .chat: read = sum("prompt_tokens"); written = sum("completion_tokens")
        case .anthropic: read = sum("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"); written = sum("output_tokens")
        // Google counts thinking apart from the answer, and charges for both.
        case .gemini: read = sum("promptTokenCount"); written = sum("candidatesTokenCount", "thoughtsTokenCount")
        }
        if all == 0 { return nil }
    }
    init(read: Int, written: Int) { self.read = read; self.written = written }
}

/// What the person's ElevenLabs account has used and has left, as ElevenLabs tells it.
struct Balance: Equatable {
    var used: Int, limit: Int, resets: Date?
    var left: Int { max(0, limit - used) }
    var text: String { "\(left.formatted()) of \(limit.formatted()) credits left" + (resets.map { ", until \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "") }
    init?(_ data: Data) {
        guard let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let u = (top["character_count"] as? NSNumber)?.intValue, let l = (top["character_limit"] as? NSNumber)?.intValue else { return nil }
        used = u; limit = l; resets = (top["next_character_count_reset_unix"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
    }
}

/// What AI narration has used this month, counted on this Mac from what the services answer. It holds numbers only, and goes nowhere.
@MainActor
final class Usage: ObservableObject {
    static let shared = Usage()
    struct Month: Codable, Equatable { var name = "", scripts: [String: Tokens] = [:], credits = 0
        /// Characters spoken by Grok, which is what it charges by. Months kept by older versions don't have it.
        var characters: Int? }
    @Published private var kept = Month()
    private static func name(_ d: Date) -> String { let c = Calendar.current.dateComponents([.year, .month], from: d); return "\(c.year ?? 0)-\(c.month ?? 0)" }
    private init() { reload() }
    func reload() { kept = Prefs.defaults.data(forKey: "aiUsage").flatMap { try? JSONDecoder().decode(Month.self, from: $0) } ?? Month() }
    /// This month's numbers. A new month starts from nothing.
    func month(_ now: Date = Date()) -> Month { kept.name == Self.name(now) ? kept : Month(name: Self.name(now)) }
    private func save(_ m: Month) { kept = m; Prefs.defaults.set(try? JSONEncoder().encode(m), forKey: "aiUsage") }
    func add(_ t: Tokens, for p: NarrationPrefs.Provider, now: Date = Date()) { var m = month(now); m.scripts[p.rawValue] = (m.scripts[p.rawValue] ?? Tokens(read: 0, written: 0)) + t; save(m) }
    func add(characters: Int, now: Date = Date()) { var m = month(now); m.characters = (m.characters ?? 0) + characters; save(m) }
    func add(credits: Int, now: Date = Date()) { var m = month(now); m.credits += credits; save(m) }
}

/// The usage part of the AI Narration settings.
struct UsageSection: View {
    @ObservedObject private var usage = Usage.shared
    let hasVoice: Bool
    @State private var balance: Balance?
    @State private var note = ""
    @State private var asking = false
    var body: some View {
        let m = usage.month(), used = NarrationPrefs.Provider.allCases.filter { m.scripts[$0.rawValue] != nil }
        Section {
            if used.isEmpty { LabeledContent("Scripts", value: "Nothing yet") }
            ForEach(used) { p in LabeledContent(p.title, value: m.scripts[p.rawValue]!.text) }
            LabeledContent("ElevenLabs", value: m.credits == 0 ? "Nothing yet" : "\(m.credits.formatted()) credits")
            if let c = m.characters { LabeledContent("Grok voices", value: "\(c.formatted()) characters") }
            HStack {
                Text("ElevenLabs account"); Spacer()
                if let balance { Text(balance.text).foregroundStyle(.secondary) }
                Button(asking ? "Checking…" : balance == nil ? "Check Balance" : "Check Again") { check() }.disabled(!hasVoice || asking).help("Asks ElevenLabs how many credits are left. Asking is free.")
            }
            if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        } header: { Text("Used this month") } footer: {
            Text("The services' own counts for what koolShot asked them, kept on this Mac. For what it cost, see your account with each service.").font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func check() {
        guard let k = Secrets.get(.voice) else { return }
        asking = true; note = ""
        Task {
            do { balance = try await Narrator.balance(key: k) } catch { balance = nil; note = error.localizedDescription }
            asking = false
        }
    }
}
