import SwiftUI

/// The voices the person has starred. Each is kept with its name and sample, so it can be picked and heard
/// before the account's list has loaded, and even if the voice came from a pasted ID and isn't in that list.
@MainActor
final class VoiceFavorites: ObservableObject {
    static let shared = VoiceFavorites()
    private struct Kept: Codable { var id: String, name: String, sample: String? }
    @Published private(set) var list: [Narrator.Voice] = []
    private init() { reload() }
    func reload() {
        let kept = Prefs.defaults.data(forKey: "aiVoiceFavorites").flatMap { try? JSONDecoder().decode([Kept].self, from: $0) } ?? []
        list = kept.map { Narrator.Voice(id: $0.id, name: $0.name, sample: Narrator.secure($0.sample)) }
    }
    private func save(_ l: [Narrator.Voice]) {
        list = l.sorted { $0.name.lowercased() < $1.name.lowercased() }
        Prefs.defaults.set(try? JSONEncoder().encode(list.map { Kept(id: $0.id, name: $0.name, sample: $0.sample?.absoluteString) }), forKey: "aiVoiceFavorites")
    }
    func has(_ id: String) -> Bool { list.contains { $0.id == id } }
    func add(_ v: Narrator.Voice) { if !v.id.isEmpty { save(list.filter { $0.id != v.id } + [v]) } }
    func remove(_ id: String) { save(list.filter { $0.id != id }) }
    /// Takes on the names and samples in a list that was just loaded, for voices renamed since they were starred.
    func refresh(from voices: [Narrator.Voice]) {
        let new = list.map { f in voices.first { $0.id == f.id } ?? f }
        if new != list { save(new) }
    }
    /// The favorites, and then the voices that aren't.
    func split(_ voices: [Narrator.Voice]) -> (favorites: [Narrator.Voice], others: [Narrator.Voice]) { (list, voices.filter { !has($0.id) }) }
    /// A voice by its ID, from a loaded list or the favorites.
    func find(_ id: String, in voices: [Narrator.Voice]) -> Narrator.Voice? { voices.first { $0.id == id } ?? list.first { $0.id == id } }
}

/// The menu of voices, favorites first, with a star to add or remove the one that's chosen.
struct VoicePicker: View {
    @Binding var voice: String
    let voices: [Narrator.Voice]
    /// What to call a chosen voice that's in neither list, such as a pasted ID.
    var unknown = "The voice from Settings"
    /// Lets a voice that's in neither list be starred, by giving it a name.
    var naming = false
    /// Only offers voices from these services, the ones there's a key for. Nil offers them all.
    var services: Set<VoiceService>?
    @ObservedObject private var favorites = VoiceFavorites.shared
    @State private var asking = false
    @State private var name = ""
    private var starred: Bool { favorites.has(voice) }

    var body: some View {
        let all = favorites.split(voices), known = favorites.find(voice, in: voices), blank = VoiceService.plain(voice).isEmpty
        let starredOnes = all.favorites.filter { services?.contains($0.service) != false || $0.id == voice }
        let sources = VoiceService.allCases.filter { s in all.others.contains { $0.service == s } }
        let mixed = Set((starredOnes + all.others).map(\.service)).count > 1
        HStack(spacing: 6) {
            Picker("", selection: $voice) {
                if blank { Text("Choose a voice").tag(voice) } else if known == nil { Text(VoiceService.of(voice) == .grok ? VoiceService.unlisted(voice) : unknown).tag(voice) }
                if !starredOnes.isEmpty { Section("Favorites") { ForEach(starredOnes) { Text(mixed ? "\($0.name) (\($0.service.name))" : $0.name).tag($0.id) } } }
                ForEach(sources) { s in
                    Section(mixed ? s.name : starredOnes.isEmpty ? "" : "Other Voices") { ForEach(all.others.filter { $0.service == s }) { Text($0.name).tag($0.id) } }
                }
            }.labelsHidden().accessibilityLabel("Voice")
            Button {
                if starred { favorites.remove(voice) } else if let known { favorites.add(known) } else { name = ""; asking = true }
            } label: { Image(systemName: starred ? "star.fill" : "star").foregroundStyle(starred ? Color.yellow : Color.secondary) }
                .buttonStyle(.borderless).disabled(blank || (known == nil && !naming))
                .help(starred ? "Remove this voice from your favorites" : "Add this voice to your favorites, at the top of the list")
                .accessibilityLabel(starred ? "Remove from Favorites" : "Add to Favorites")
        }
        .alert("Name This Voice", isPresented: $asking) {
            TextField("Name", text: $name)
            Button("Add to Favorites") { let n = name.trimmingCharacters(in: .whitespaces); favorites.add(.init(id: voice, name: n.isEmpty ? VoiceService.plain(voice) : n)) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("It isn't in your list of voices, so give it a name you'll know it by.") }
    }
}
