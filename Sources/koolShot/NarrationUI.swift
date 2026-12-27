import AVFoundation
import AppKit
import SwiftUI

/// Whether AI narration is part of this build at all. Set to false and it is gone: no Settings tab, no button, nothing sent anywhere.
enum NarrationFeature { static let included = true }

/// Its own tab in Settings, apart from everything else, and off until the terms are agreed to and it's switched on.
struct NarrationSettings: View {
    @AppStorage("aiTermsAgreed", store: Prefs.defaults) private var agreed = 0
    @AppStorage("aiNarration", store: Prefs.defaults) private var on = false
    @AppStorage("aiProvider", store: Prefs.defaults) private var provider = ""
    @State private var model = NarrationPrefs.model
    @AppStorage("aiAddress", store: Prefs.defaults) private var address = ""
    @AppStorage("aiVoice", store: Prefs.defaults) private var voice = ""
    @State private var scriptKey = ""
    @State private var voiceKey = ""
    @State private var hasScript = Secrets.has(.script(NarrationPrefs.provider))
    @State private var hasVoice = Secrets.has(VoiceService.of(NarrationPrefs.voice).key)
    @State private var hasEleven = Secrets.has(.voice)
    @State private var voices: [Narrator.Voice] = []
    @ObservedObject private var favorites = VoiceFavorites.shared
    @State private var note = ""
    @State private var loading = false
    @State private var showTerms = false
    /// What Connect found: nil before it's pressed.
    @State private var link: (good: Bool, text: String)?
    @State private var linking = false
    @State private var voiceNote = ""
    @State private var player: AVPlayer?
    @State private var playing = ""
    @State private var making = false
    /// The services with a key saved, ticked in the lists.
    @State private var writers = NarrationSettings.savedWriters
    @State private var speakers = VoiceService.usable
    private static var savedWriters: Set<String> { Set(NarrationPrefs.Provider.allCases.filter { Secrets.has(.script($0)) }.map(\.rawValue)) }
    private var speaker: VoiceService { .of(voice) }
    private var ok: Bool { agreed >= NarrationPrefs.termsVersion }
    private var chosen: NarrationPrefs.Provider { NarrationPrefs.Provider(rawValue: provider) ?? NarrationPrefs.provider }
    /// Each service remembers its own model and has its own key.
    private func show(_ p: NarrationPrefs.Provider) { model = Prefs.defaults.string(forKey: p.modelKey) ?? ""; if model.isEmpty { model = p.model }; hasScript = Secrets.has(.script(p)); scriptKey = ""; link = nil }

    var body: some View {
        Form {
            Section {
                Label("AI narration sends parts of a recording to other companies. Nothing else in koolShot does. It's off unless you turn it on here.", systemImage: "exclamationmark.shield")
                    .font(.system(size: 12.5)).foregroundStyle(.primary)
                Toggle("I've read and agree to the AI narration terms", isOn: Binding(get: { ok }, set: { agreed = $0 ? NarrationPrefs.termsVersion : 0; if !$0 { on = false } })).toggleStyle(.checkbox)
                Button("Read the Terms") { showTerms = true }
                Toggle("Turn on AI narration", isOn: Binding(get: { on && ok }, set: { on = $0 && ok })).disabled(!ok)
            } header: { Text("Optional, and off to begin with") } footer: {
                Text(ok ? "When it's on, a Narrate button appears in the editor for recordings." : "Agree to the terms to be able to turn it on.").font(.caption).foregroundStyle(.secondary)
            }
            if on && ok {
                Section {
                    Picker("Service", selection: Binding(get: { chosen.rawValue }, set: { provider = $0; show(NarrationPrefs.Provider(rawValue: $0) ?? .anthropic) })) { ForEach(NarrationPrefs.Provider.allCases) { Text($0.title + (writers.contains($0.rawValue) ? "  ✓" : "")).tag($0.rawValue) } }
                    if chosen == .other { TextField("Address", text: $address, prompt: Text("https://example.com/v1")) }
                    HStack {
                        TextField("Model", text: Binding(get: { model }, set: { model = $0; Prefs.defaults.set($0, forKey: chosen.modelKey); link = nil }), prompt: Text(chosen.model.isEmpty ? "The model's name" : chosen.model))
                        if !chosen.models.isEmpty {
                            Menu("Choose") { ForEach(chosen.models, id: \.self) { m in Button(m) { model = m; Prefs.defaults.set(m, forKey: chosen.modelKey); link = nil } } }.fixedSize().accessibilityLabel("Choose a model")
                        }
                    }
                    key("API key", $scriptKey, has: hasScript) { hasScript = Secrets.set(scriptKey, for: .script(chosen)) && !scriptKey.trimmingCharacters(in: .whitespaces).isEmpty; scriptKey = ""; link = nil; writers = Self.savedWriters }
                    HStack(spacing: 8) {
                        Button(linking ? "Connecting…" : "Connect") { connect() }.disabled(!hasScript || linking).help("Asks \(chosen.company) one very short question, to check the key and the model work")
                        if let link {
                            Label(link.text, systemImage: link.good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").font(.caption)
                                .foregroundStyle(link.good ? Color.green : Color.red).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } header: { Text("Writes the script") } footer: {
                    Text(chosen == .other ? "Any service that speaks the same language as OpenAI's chat API. The address must start with https." : "Uses your own \(chosen.company) account. Save a key for as many services as you like (✓ means saved). This one is used to begin with, and you can switch in the Narrate window. The first model listed is the most capable; the others are faster and cost less. You can type any other model name.").font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    // The voice says which service it's from, so changing the service brings back the voice last used with it.
                    Picker("Service", selection: Binding(get: { speaker }, set: { s in if s != speaker { voice = Prefs.defaults.string(forKey: s.voiceKey) ?? s.firstVoice } })) { ForEach(VoiceService.allCases) { Text($0.title + (speakers.contains($0) ? "  ✓" : "")).tag($0) } }
                    key("\(speaker.name) API key", $voiceKey, has: hasVoice) { hasVoice = Secrets.set(voiceKey, for: speaker.key) && !voiceKey.trimmingCharacters(in: .whitespaces).isEmpty; voiceKey = ""; voices = []; hasEleven = Secrets.has(.voice); speakers = VoiceService.usable }
                    HStack {
                        Button(loading ? "Loading…" : "Load My Voices") { load() }.disabled(!hasVoice || loading)
                        if !voices.isEmpty || !favorites.list.isEmpty || !voice.isEmpty {
                            VoicePicker(voice: $voice, voices: voices, unknown: "Voice ID below", naming: true)
                            Button { play() } label: { Label(making ? "Making…" : playing.isEmpty ? "Play Sample" : "Stop", systemImage: playing.isEmpty ? "play.circle" : "stop.circle") }
                                .disabled(making || (sample == nil && playing.isEmpty)).help(sample == nil ? "Choose a voice from the list to hear it" : speaker == .grok ? "The first time, Grok makes a short sample, which it charges for as about 60 characters. It's kept, so playing it again is free." : "Plays ElevenLabs' own short recording of this voice. It uses none of your credits.")
                        }
                    }
                    TextField("Voice ID", text: Binding(get: { VoiceService.plain(voice) }, set: { voice = speaker.full($0.trimmingCharacters(in: .whitespaces)) }), prompt: Text("Or paste a voice ID"))
                    if !voiceNote.isEmpty { Label(voiceNote, systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green) }
                } header: { Text("Speaks it") } footer: {
                    Text(note.isEmpty ? (speaker == .grok ? "Uses your own xAI account: make a key at console.x.ai. Your script goes to xAI, under its terms, and it charges by the character. " : "") + "Keys are kept in this Mac's Keychain and go only to the service they're for." : note).font(.caption).foregroundStyle(note.isEmpty ? Color.secondary : Color.red)
                }
                BackingSettings()
                UsageSection(hasVoice: hasEleven)
            }
        }
        .onChange(of: voice) { old, new in
            if !VoiceService.plain(new).isEmpty { Prefs.defaults.set(new, forKey: VoiceService.of(new).voiceKey) }
            if !playing.isEmpty { play() }
            if VoiceService.of(old) != VoiceService.of(new) { voices = []; voiceKey = ""; note = ""; voiceNote = ""; hasVoice = Secrets.has(VoiceService.of(new).key) }
        }
        .sheet(isPresented: $showTerms) {
            VStack(alignment: .leading, spacing: 12) {
                Text("AI narration terms").font(.title3.weight(.semibold))
                ScrollView { Text(NarrationPrefs.terms).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                HStack { Link("Privacy policy", destination: Store.privacy); Spacer(); Button("Close") { showTerms = false }.keyboardShortcut(.defaultAction) }
            }.padding(20).frame(width: 520, height: 480)
        }
    }
    private func key(_ title: String, _ text: Binding<String>, has: Bool, save: @escaping () -> Void) -> some View {
        HStack {
            SecureField(title, text: text, prompt: Text(has ? "Saved. Type a new one to replace it." : "Paste your key"))
            Button(text.wrappedValue.isEmpty && has ? "Remove" : "Save") { save() }.disabled(text.wrappedValue.isEmpty && !has)
        }
    }
    private func load() {
        let s = speaker
        guard let k = Secrets.get(s.key) else { return }
        loading = true; note = ""; voiceNote = ""
        Task {
            do { let got = try await Narrator.voices(s, key: k); guard s == speaker else { loading = false; return }; voices = got; favorites.refresh(from: voices); if voices.isEmpty { note = "That account has no voices yet." } else { voiceNote = "Connected. \(voices.count) voice\(voices.count == 1 ? "" : "s") to choose from, each with a sample\(s == .elevenlabs ? " that costs nothing to play" : " you can play")." } } catch { note = error.localizedDescription + " You can still paste a voice ID." }
            loading = false
        }
    }
    /// The recording for the voice that's chosen, if it came from the list or the favorites.
    private var sample: URL? { Narrator.sample(of: voice, in: voices) }
    private func play() {
        player?.pause(); player = nil
        if !playing.isEmpty { playing = ""; return }
        guard let u = sample, !making else { return }
        let v = voice
        making = u.isFileURL && !FileManager.default.fileExists(atPath: u.path)
        Task {
            do { try await Narrator.prepareSample(of: v, in: voices) } catch { making = false; note = error.localizedDescription; return }
            making = false
            guard v == voice, playing.isEmpty else { return }
            let p = AVPlayer(url: u)
            player = p; playing = v
            NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: p.currentItem, queue: .main) { _ in Task { @MainActor in playing = ""; player = nil } }
            p.play()
        }
    }
    private func connect() {
        let p = chosen, name = model.trimmingCharacters(in: .whitespaces)
        let base = p == .other ? address : p.address
        guard let k = Secrets.get(.script(p)) else { return }
        guard !name.isEmpty else { link = (false, "Type or choose a model first."); return }
        guard let url = Narrator.endpoint(base, p.kind, model: name) else { link = (false, "The address must start with https."); return }
        linking = true; link = nil
        Task {
            do { try await Narrator.connect(url: url, p.kind, from: p.company.prefix(1).uppercased() + p.company.dropFirst(), key: k, model: name) { Usage.shared.add($0, for: p) }; link = (true, "Connected. \(p.company.prefix(1).uppercased() + p.company.dropFirst()) answered with \(name).") }
            catch { link = (false, error.localizedDescription) }
            linking = false
        }
    }
}

/// One narration being made: the intent, the script to check and change, then the voice.
@MainActor
final class NarrationJob: ObservableObject {
    enum Phase: Equatable { case intent, reading, writing, script, speaking, heard, failed(String) }
    @Published var phase = Phase.intent
    @Published var intent = ""
    @Published var lines: [Narrator.Line] = []
    @Published var progress = 0.0
    let asset: AVAsset, marks: [Annotation], kept: ClosedRange<Double>, cuts: [ClosedRange<Double>], duration: Double
    var onDone: ([(AddedSound, URL)], Int) -> Void = { _, _ in }, onClose: () -> Void = {}
    var length: Double { Cuts.length(kept, cuts) }
    var busy: Bool { phase == .reading || phase == .writing || phase == .speaking }
    /// How many characters the voice service will be asked to speak, which is what it charges by.
    var characters: Int { lines.reduce(0) { $0 + $1.text.count } }
    private var run = 0
    /// What this narration has used so far at each script service, every try included.
    @Published private var used: [(who: String, tokens: Tokens)] = []
    var tokens: Tokens? { used.isEmpty ? nil : used.dropFirst().reduce(used[0].tokens) { $0 + $1.tokens } }
    @Published var credits = 0
    /// Characters Grok has spoken.
    @Published var spoken = 0
    @Published var balance: Balance?
    /// The same in words, or nothing before anything has been used.
    var usedText: String {
        (used.map { "\($0.who) \($0.tokens.text)" } + [credits > 0 ? "ElevenLabs \(credits.formatted()) credits" + (balance.map { " (\($0.left.formatted()) left)" } ?? "") + (uncounted ? ", plus the music" : "") : nil, spoken > 0 ? "Grok \(spoken.formatted()) characters" : nil].compactMap { $0 }).joined(separator: "  ·  ")
    }
    /// Who writes the script. It starts as the service in Settings and can be changed for each try, model and all.
    @Published var service = NarrationPrefs.firstWriter ?? NarrationPrefs.provider { didSet { if service != oldValue { model = NarrationPrefs.model(for: service) } } }
    @Published var model = NarrationPrefs.model(for: NarrationPrefs.firstWriter ?? NarrationPrefs.provider)
    let services = NarrationPrefs.writers
    var who: String { service == .other ? "the script service" : service.company }
    /// The models to choose from: the service's own, and the one named in Settings.
    var models: [String] { let own = service.models, set = NarrationPrefs.model(for: service); return own.contains(set) ? own : [set] + own }

    /// A script that came back. Each is kept, with any changes made to it, so they can be compared.
    struct Draft: Identifiable { let id = UUID(); let title: String, company: String; var lines: [Narrator.Line], style: String, effects: [Narrator.Effect] }
    @Published private(set) var drafts: [Draft] = []
    @Published private(set) var draft: UUID?
    /// Puts what's been changed back into the script it belongs to.
    private func stash() { if let i = drafts.firstIndex(where: { $0.id == draft }) { drafts[i].lines = lines; drafts[i].style = style; drafts[i].effects = effects } }
    func show(draft id: UUID?) {
        guard id != draft, let d = drafts.first(where: { $0.id == id }) else { return }
        stash(); draft = d.id; lines = d.lines; style = d.style; effects = d.effects
    }
    /// A narration that was made: one script in one voice, with the music and effects made for it. Each is kept until one is used.
    struct Take: Identifiable { let id = UUID(); let title: String, file: URL, dropped: Int, voice: String, voiceName: String, draft: UUID?, sounds: [(AddedSound, URL)], note: String }
    @Published private(set) var takes: [Take] = []
    @Published private(set) var take: UUID?
    /// The take that's chosen now.
    var made: Take? { takes.first { $0.id == take } }
    /// Chooses a take, and goes back to the script and the voice it was made from.
    func show(take id: UUID) {
        guard id != take, let t = takes.first(where: { $0.id == id }) else { return }
        play(nil); take = id; show(draft: t.draft); voice = t.voice
    }
    /// Everything made so far, to be thrown away except for what's used.
    private var files: Set<URL> = []
    private var closed = false
    /// Asks how many credits are left, once a voice has been made. It's free, and if the key isn't allowed to ask, nothing is shown.
    func loadBalance() {
        guard NarrationPrefs.on, let key = Secrets.get(.voice) else { return }
        Task { balance = try? await Narrator.balance(key: key) }
    }
    /// The voice this narration is spoken in. It starts as the one in Settings and can be changed for each try.
    @Published var voice = NarrationPrefs.firstVoice
    @Published var voices: [Narrator.Voice] = []
    @Published var voiceNote = ""
    /// What is playing now: a voice's sample or the narration just made.
    @Published var playing: URL?
    private var player: AVPlayer?, ended: NSObjectProtocol?
    var voiceName: String { VoiceFavorites.shared.find(voice, in: voices)?.name ?? (voice == NarrationPrefs.voice && speaker == .elevenlabs ? "the voice from Settings" : VoiceService.unlisted(voice)) }
    var sample: URL? { Narrator.sample(of: voice, in: voices) }
    var speaker: VoiceService { .of(voice) }
    @Published private(set) var makingSample = false
    /// Plays the chosen voice's sample, making it first if it has to be made.
    func playSample() {
        guard let u = sample, !makingSample else { return }
        if playing == u { play(nil); return }
        let v = voice
        makingSample = u.isFileURL && !FileManager.default.fileExists(atPath: u.path)
        Task {
            do { try await Narrator.prepareSample(of: v, in: voices) } catch { makingSample = false; voiceNote = error.localizedDescription; return }
            makingSample = false
            if v == voice, playing != u, phase == .script { play(u) }
        }
    }

    /// Asks each service there's a key for which voices it has, once. Listing them costs nothing.
    func loadVoices() {
        guard voices.isEmpty, NarrationPrefs.on else { return }
        Task {
            var all: [Narrator.Voice] = [], notes: [String] = []
            for s in VoiceService.allCases {
                guard let key = Secrets.get(s.key) else { continue }
                do { let got = try await Narrator.voices(s, key: key); all += got; if got.isEmpty { notes.append("Your \(s.name) account has no voices yet.") } }
                catch { notes.append("The voices from \(s.name) couldn't be loaded, so only your favorites and the voice from Settings are here. " + error.localizedDescription) }
            }
            voices = all; VoiceFavorites.shared.refresh(from: all); voiceNote = notes.joined(separator: "\n")
        }
    }
    /// Plays a sound, or stops it if it's the one playing.
    func play(_ url: URL?) {
        let same = url == playing
        player?.pause(); player = nil; playing = nil
        if let ended { NotificationCenter.default.removeObserver(ended) }; ended = nil
        guard let url, !same else { return }
        start(AVPlayerItem(url: url), as: url)
    }
    private func start(_ item: AVPlayerItem, as url: URL) {
        let p = AVPlayer(playerItem: item); player = p; playing = url
        ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: p.currentItem, queue: .main) { [weak self] _ in Task { @MainActor in self?.play(nil) } }
        p.play()
    }
    // Music and effects, if they're wanted.
    @Published var wantsMusic = BackingPrefs.music { didSet { BackingPrefs.music = wantsMusic } }
    @Published var wantsEffects = BackingPrefs.effects { didSet { BackingPrefs.effects = wantsEffects } }
    @Published var style = BackingPrefs.style
    /// The person's own music, used instead of having some made.
    @Published var ownMusic: URL?
    @Published var effects: [Narrator.Effect] = []
    /// What went wrong with the music or the effects. The narration is kept all the same.
    var backingNote: String { made?.note ?? "" }
    /// Made once and kept while other voices are tried, so they're not paid for twice.
    private(set) var music: (from: String, file: URL)?, fx: (from: [Narrator.Effect], file: URL)?
    private var readyEffects: [Narrator.Effect] { effects.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty && $0.start < length } }
    private var musicSource: String { ownMusic.map { "file:" + $0.path } ?? style.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Whether making the voice will also ask for these, or they're already made.
    var asksMusic: Bool { wantsMusic && ownMusic == nil && !musicSource.isEmpty && music?.from != musicSource }
    var asksEffects: Bool { wantsEffects && !readyEffects.isEmpty && fx?.from != readyEffects }
    var effectCredits: Int { Int((readyEffects.reduce(0) { $0 + $1.seconds } * Narrator.effectCredits).rounded(.up)) }
    /// Everything to be added to the recording.
    var sounds: [(AddedSound, URL)] { made?.sounds ?? [] }
    private func together(_ narration: URL) -> [(AddedSound, URL)] {
        [(.narration, narration)] + (wantsMusic ? music.map { [(.music, $0.file)] } ?? [] : []) + (wantsEffects ? fx.map { [(.effects, $0.file)] } ?? [] : [])
    }
    func chooseMusic() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.audio]; p.message = "Choose music you have the right to use."
        if p.runModal() == .OK { ownMusic = p.url }
    }
    /// Plays everything together, as loud as each starts out in the recording.
    func playAll() {
        let all = sounds
        guard let first = all.first?.1 else { return }
        if playing == first || all.count == 1 { play(first); return }
        play(nil)
        Task {
            let comp = AVMutableComposition(), mix = AVMutableAudioMix()
            for (kind, u) in all {
                let a = AVURLAsset(url: u)
                guard let t = try? await a.loadTracks(withMediaType: .audio).first, let long = try? await a.load(.duration), let to = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
                try? to.insertTimeRange(CMTimeRange(start: .zero, duration: long), of: t, at: .zero)
                let p = AVMutableAudioMixInputParameters(track: to); p.setVolume(Float(kind.edit.volume), at: .zero); mix.inputParameters.append(p)
            }
            guard phase == .heard, made?.file == first else { return }
            let item = AVPlayerItem(asset: comp); item.audioMix = mix
            start(item, as: first)
        }
    }
    /// Makes the music and effects that aren't made yet. A problem with either is noted, and the rest goes on.
    private func makeBacking(key: String?, folder: URL, still: () -> Bool) async -> String {
        var notes: [String] = []
        func used(_ n: Int) { Usage.shared.add(credits: n); credits += n }
        let source = musicSource
        if wantsMusic, !source.isEmpty, music?.from != source {
            music = nil
            step = ownMusic == nil ? "Making the music…" : "Adding your music…"
            do {
                let f: URL
                if let own = ownMusic { f = try await Narrator.lay(music: own, kept: kept, cuts: cuts, duration: duration, into: folder) }
                else if let key { f = try await Narrator.makeMusic(source, key: key, kept: kept, cuts: cuts, duration: duration, into: folder) { if let n = $0 { used(n) } else { uncounted = true } } }
                else { throw Narrator.Problem("ElevenLabs makes it, and there's no ElevenLabs key in Settings. You can use a music file of your own.") }
                music = (source, f); files.insert(f)
            } catch { notes.append("No music: " + error.localizedDescription) }
        }
        guard still() else { return "" }
        let want = readyEffects
        if wantsEffects, fx?.from != want {
            fx = nil
            if !want.isEmpty {
                step = "Making the sound effects…"
                do {
                    guard let key else { throw Narrator.Problem("ElevenLabs makes them, and there's no ElevenLabs key in Settings.") }
                    fx = (want, try await Narrator.makeEffects(want, key: key, kept: kept, cuts: cuts, duration: duration, into: folder, used: used))
                    if let f = fx { files.insert(f.file) }
                } catch { notes.append("No sound effects: " + error.localizedDescription) }
            }
        }
        return notes.joined(separator: "\n")
    }
    @Published private(set) var step = ""
    /// True when ElevenLabs made music without saying what it charged.
    @Published private var uncounted = false

    /// Keeps the take that's chosen, and what goes with it. The others are thrown away.
    func use() {
        guard let m = made else { return }
        files.subtract(m.sounds.map(\.1))
        discard(); onDone(m.sounds, m.dropped)
    }
    /// Throws away everything that was made and not kept.
    func discard() { closed = true; play(nil); takes = []; take = nil; music = nil; fx = nil; files.forEach { try? FileManager.default.removeItem(at: $0) }; files = [] }

    init(asset: AVAsset, marks: [Annotation], kept: ClosedRange<Double>, cuts: [ClosedRange<Double>], duration: Double) {
        self.asset = asset; self.marks = marks; self.kept = kept; self.cuts = cuts; self.duration = duration
        intent = Prefs.defaults.string(forKey: "aiLastIntent") ?? ""
    }
    func write() {
        let want = intent.trimmingCharacters(in: .whitespacesAndNewlines)
        let service = service, model = model.trimmingCharacters(in: .whitespaces), kind = service.kind, json = service != .other, who = service == .other ? "The script service" : service.company
        guard !want.isEmpty, !busy, NarrationPrefs.on, !model.isEmpty, let key = Secrets.get(.script(service)), let url = Narrator.endpoint(NarrationPrefs.address(for: service), kind, model: model) else { return }
        Prefs.defaults.set(want, forKey: "aiLastIntent")
        run += 1; let mine = run
        phase = .reading; progress = 0
        Task {
            do {
                let seen = await Narrator.readings(asset, kept: kept, cuts: cuts) { [weak self] p in if self?.run == mine { self?.progress = p } }
                guard run == mine else { return }
                phase = .writing
                let notes = Narrator.notes(readings: seen, marks: marks, kept: kept, cuts: cuts)
                let got = try await Narrator.write(intent: want, notes: notes, length: length, url: url, kind, from: who, key: key, model: model, json: json, music: wantsMusic && ownMusic == nil, effects: wantsEffects) { [weak self] t in
                    Usage.shared.add(t, for: service)
                    guard let self else { return }
                    let name = service == .other ? "Script" : service.company
                    if let i = used.firstIndex(where: { $0.who == name }) { used[i].tokens = used[i].tokens + t } else { used.append((name, t)) }
                }
                guard run == mine else { return }
                stash()
                lines = got.lines; if let m = got.music { style = m }; if wantsEffects { effects = got.effects }
                let company = service == .other ? "your service" : service.company
                let d = Draft(title: "\(drafts.count + 1). \(company), \(model)", company: company, lines: lines, style: style, effects: effects)
                drafts.append(d); draft = d.id; phase = .script
            } catch { if run == mine { phase = .failed(error.localizedDescription) } }
        }
    }
    func speak() {
        let say = lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !say.isEmpty, !busy, NarrationPrefs.on, let key = Secrets.get(speaker.key) else { return }
        run += 1; let mine = run
        play(nil); stash()
        let name = VoiceFavorites.shared.find(voice, in: voices)?.name, from = draft
        phase = .speaking; progress = 0; step = "Making the voice…"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("koolShot/narration"), voice = voice, grok = speaker == .grok
        Task {
            do {
                let made = try await Narrator.speak(say, voice: voice, key: key, kept: kept, cuts: cuts, duration: duration, into: folder, used: { [weak self] n in if grok { Usage.shared.add(characters: n); self?.spoken += n } else { Usage.shared.add(credits: n); self?.credits += n } }) { [weak self] p in if self?.run == mine { self?.progress = p } }
                guard run == mine else { try? FileManager.default.removeItem(at: made.file); return }
                files.insert(made.file)
                let note = await makeBacking(key: Secrets.get(.voice), folder: folder) { self.run == mine }
                if closed { discard() }
                guard run == mine else { return }
                let who = VoiceService.of(voice).name, writer = drafts.count > 1 ? drafts.first { $0.id == from }.map { ", script " + $0.title.prefix { $0 != "." } + " by " + $0.company } : nil
                let t = Take(title: "\(name ?? VoiceService.unlisted(voice)) (\(who))\(writer ?? "")", file: made.file, dropped: made.dropped, voice: voice, voiceName: voiceName, draft: from, sounds: together(made.file), note: note)
                takes.append(t); take = t.id; phase = .heard
            } catch { if run == mine { phase = .failed(error.localizedDescription) } }
        }
    }
    func stop() { run += 1; play(nil); if busy { phase = lines.isEmpty ? .intent : .script } }
}

struct NarrationView: View {
    @ObservedObject var job: NarrationJob
    @ObservedObject private var favorites = VoiceFavorites.shared
    @StateObject private var dictation = Dictation()
    static let height = 540.0
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Narrate this recording").font(.title3.weight(.semibold))
            switch job.phase {
            case .intent, .failed:
                Text("Say what the video is for and who it's for. koolShot reads the screen through the recording and asks \(job.who) for a script to fit.").font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                TextEditor(text: $job.intent).font(.system(size: 13)).scrollContentBackground(.hidden).padding(.horizontal, 6).padding(.vertical, 9).frame(height: 118)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor))).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(dictation.listening ? Color.red.opacity(0.7) : Color.primary.opacity(0.15)))
                    .accessibilityLabel("What the video is for")
                    .overlay(alignment: .bottomTrailing) { DictateButton(dictation: dictation, text: $job.intent).padding(6) }
                if dictation.listening || !dictation.note.isEmpty {
                    Text(dictation.listening ? "Listening… talk, then click the button again to stop." : dictation.note).font(.caption).foregroundStyle(dictation.listening ? Color.red : Color.orange).fixedSize(horizontal: false, vertical: true)
                }
                writerRow
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Suggest background music", isOn: $job.wantsMusic)
                    Toggle("Suggest sound effects", isOn: $job.wantsEffects)
                    Text("Both are optional, and each goes on its own sound row. You can change what's suggested before anything is made.").font(.caption).foregroundStyle(.secondary)
                }.toggleStyle(.checkbox).font(.system(size: 13))
                if case .failed(let why) = job.phase { Label(why, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12.5)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                Text("Sent to \(job.who): what you type here, the text on screen in this recording, and what you drew. Not the video or your sound.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                HStack {
                    Button("Cancel") { job.discard(); job.onClose() }.keyboardShortcut(.cancelAction)
                    Spacer()
                    if !job.lines.isEmpty { Button("Back to the Script") { job.phase = .script } }
                    Button("Write Script") { dictation.stop(); job.write() }.keyboardShortcut(.defaultAction).disabled(job.intent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            case .reading, .writing, .speaking:
                Spacer()
                VStack(spacing: 10) {
                    if job.phase == .writing { ProgressView() } else { ProgressView(value: job.progress) }
                    Text(job.phase == .reading ? "Reading the screen through the recording…" : job.phase == .writing ? "Waiting for the script…" : job.step).font(.system(size: 13)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity)
                Spacer()
                HStack { Spacer(); Button("Stop") { job.stop() } }
            case .script:
                Text("Check the script and change anything. Each line starts at the time beside it.").font(.system(size: 12.5)).foregroundStyle(.secondary)
                if job.drafts.count > 1 {
                    Picker("Script", selection: Binding(get: { job.draft }, set: { job.show(draft: $0) })) { ForEach(job.drafts) { Text($0.title).tag(Optional($0.id)) } }.font(.system(size: 13)).frame(maxWidth: 400, alignment: .leading).help("Every script you've had written is kept here, with your changes, until you close this window.")
                }
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach($job.lines) { $l in
                            HStack(alignment: .top, spacing: 8) {
                                TextField("", value: $l.start, format: .number.precision(.fractionLength(0...1))).frame(width: 52).multilineTextAlignment(.trailing).accessibilityLabel("Starts at, in seconds")
                                Text("s").foregroundStyle(.secondary).padding(.top, 3)
                                TextField("", text: $l.text, axis: .vertical).lineLimit(1...4).accessibilityLabel("What's said")
                                Button { job.lines.removeAll { $0.id == l.id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).help("Remove this line").accessibilityLabel("Remove this line")
                            }
                        }
                        if job.wantsEffects {
                            Divider().padding(.vertical, 4)
                            ForEach($job.effects) { $e in
                                HStack(alignment: .top, spacing: 8) {
                                    TextField("", value: $e.start, format: .number.precision(.fractionLength(0...1))).frame(width: 52).multilineTextAlignment(.trailing).accessibilityLabel("Effect starts at, in seconds")
                                    Text("s").foregroundStyle(.secondary).padding(.top, 3)
                                    Image(systemName: "sparkles").foregroundStyle(.orange).padding(.top, 4).help("A sound effect")
                                    TextField("", text: $e.text, prompt: Text("Describe the sound, such as a soft click")).accessibilityLabel("The sound effect")
                                    Button { job.effects.removeAll { $0.id == e.id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).help("Remove this effect").accessibilityLabel("Remove this effect")
                                }
                            }
                            HStack { Button("Add a Sound Effect") { job.effects.append(.init(start: 0, text: "")) }.controlSize(.small).disabled(job.effects.count >= Narrator.mostEffects); Spacer() }
                        }
                    }.padding(.vertical, 2)
                }
                voiceRow
                backingRow
                Text(cost + " The video is \(Clip.stamp(job.length)) long.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                usedRow
                HStack {
                    Button("Cancel") { job.discard(); job.onClose() }.keyboardShortcut(.cancelAction)
                    Button("Write Another") { job.play(nil); job.phase = .intent }.help("Have it written again, by the same service or another. This script is kept.")
                    if !job.takes.isEmpty { Button("Compare Takes") { job.play(nil); job.phase = .heard } }
                    Spacer()
                    Button("Make Voice") { job.speak() }.keyboardShortcut(.defaultAction).disabled(job.lines.isEmpty || job.voice.isEmpty)
                }
            case .heard:
                Text(job.takes.count > 1 ? "Listen to each one and use the one you like best." : "Listen to it. Use it, or make another with a different voice or script and compare them.").font(.system(size: 12.5)).foregroundStyle(.secondary)
                if job.takes.count < 2 { Spacer() }
                if job.takes.count > 1 {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(job.takes.enumerated()), id: \.element.id) { i, t in
                                let mine = t.id == job.take, on = job.playing == t.file
                                HStack(spacing: 10) {
                                    Button { job.show(take: t.id); job.playAll() } label: { Image(systemName: on ? "stop.circle.fill" : "play.circle.fill").font(.system(size: 20)) }.buttonStyle(.plain).foregroundStyle(Color.accentColor).help(on ? "Stop" : "Play this one").accessibilityLabel("\(on ? "Stop" : "Play") take \(i + 1)")
                                    Button { job.show(take: t.id) } label: {
                                        HStack { Text("\(i + 1). \(t.title)").font(.system(size: 13, weight: mine ? .semibold : .regular)).lineLimit(1).truncationMode(.middle); Spacer(); if mine { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) } }.contentShape(Rectangle())
                                    }.buttonStyle(.plain).accessibilityAddTraits(mine ? .isSelected : [])
                                }.padding(.horizontal, 10).padding(.vertical, 6).background(RoundedRectangle(cornerRadius: 6).fill(mine ? Color.accentColor.opacity(0.14) : .clear))
                            }
                        }
                    }.frame(maxHeight: 190)
                }
                VStack(spacing: 12) {
                    Button { job.playAll() } label: { Label(job.playing != nil && job.playing == job.made?.file ? "Stop" : job.sounds.count > 1 ? "Play It All Together" : "Play the Narration", systemImage: job.playing != nil && job.playing == job.made?.file ? "stop.fill" : "play.fill").padding(.horizontal, 8) }
                        .controlSize(.large)
                    Text("Spoken by \(job.made?.voiceName ?? job.voiceName)\(job.sounds.count > 1 ? ", with " + job.sounds.dropFirst().map { $0.0.title.lowercased() }.joined(separator: " and ") : "").").font(.system(size: 13)).foregroundStyle(.secondary)
                    if !job.backingNote.isEmpty { Text(job.backingNote).font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true) }
                    if job.sounds.count > 1 { Text("Each goes on its own sound row, where you can mute it, fade it or change how loud it is.").font(.caption).foregroundStyle(.secondary) }
                    if (job.made?.dropped ?? 0) > 0 { Text("\(job.made?.dropped ?? 0) line\((job.made?.dropped ?? 0) == 1 ? "" : "s") didn't fit before the next one and were left out.").font(.caption).foregroundStyle(.orange) }
                }.frame(maxWidth: .infinity)
                Spacer()
                Text("Another take uses about \(job.characters.formatted()) more ElevenLabs credits, or Grok characters. Music and effects are kept as they are unless you change them. Takes you don't use are thrown away.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                usedRow
                HStack {
                    Button("Cancel") { job.discard(); job.onClose() }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Make Another") { job.play(nil); job.phase = .script }
                    Button("Use This Narration") { job.use() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20).frame(width: 560, height: Self.height)
        .onChange(of: job.phase) { if job.phase == .script { job.loadVoices() }; if job.phase == .heard { job.loadBalance() }; if job.phase != .intent { dictation.stop() } }
        .onDisappear { dictation.stop() }
        .onAppear { if job.phase == .script { job.loadVoices() } }
    }
    /// Who writes the script: any service with a key saved in Settings, and which of its models.
    @ViewBuilder private var writerRow: some View {
        HStack(spacing: 8) {
            Picker("Written by", selection: $job.service) {
                if !job.services.contains(job.service) { Text(job.service.title).tag(job.service) }
                ForEach(job.services) { Text($0.title).tag($0) }
            }.fixedSize()
            Picker("Model", selection: $job.model) { ForEach(job.models, id: \.self) { Text($0).tag($0) } }.labelsHidden().fixedSize().accessibilityLabel("Model")
            Spacer()
        }.font(.system(size: 13)).help("Add keys for more services in Settings, under AI Narration.")
    }
    /// The music: described and made, or a file of the person's own. And whether there are effects.
    @ViewBuilder private var backingRow: some View {
        HStack(spacing: 8) {
            Toggle("Music", isOn: $job.wantsMusic).toggleStyle(.checkbox)
            if job.wantsMusic {
                if let own = job.ownMusic {
                    Label(own.lastPathComponent, systemImage: "music.note").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    Button("Remove") { job.ownMusic = nil }.controlSize(.small)
                    Spacer()
                } else {
                    TextField("", text: $job.style, prompt: Text("Describe the music")).accessibilityLabel("What the music is like")
                    Menu("Styles") { ForEach(BackingPrefs.styles, id: \.0) { s in Button(s.0) { job.style = s.1 } } }.fixedSize()
                    Button("My File…") { job.chooseMusic() }.help("Use your own music instead. Nothing is sent or charged for it.")
                }
            } else { Spacer() }
        }.font(.system(size: 13))
        Toggle("Sound effects", isOn: $job.wantsEffects).toggleStyle(.checkbox).font(.system(size: 13))
    }
    /// What this narration has used at each service.
    @ViewBuilder private var usedRow: some View {
        if !job.usedText.isEmpty { Label("Used so far: " + job.usedText, systemImage: "gauge.with.dots.needle.33percent").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    }
    /// What Make Voice sends, to whom, and what it uses there.
    private var cost: String {
        let n = job.characters.formatted(), music = job.asksMusic ? "music, charged by its length" : nil
        if job.speaker == .grok {
            let extra = [job.asksEffects ? "effects, about \(job.effectCredits.formatted()) credits" : nil, music].compactMap { $0 }
            return "Make Voice sends this to Grok: \(n) characters each time, which is what it charges by." + (extra.isEmpty ? "" : " ElevenLabs makes the " + extra.joined(separator: ", and the ") + ".")
        }
        return "Make Voice sends this to ElevenLabs: about \(n) credits for the voice each time\(job.asksEffects ? ", \(job.effectCredits.formatted()) for the effects" : "")\(music.map { ", and " + $0 } ?? "")."
    }
    /// Which voice speaks it, with a sample to hear first.
    @ViewBuilder private var voiceRow: some View {
        HStack(spacing: 8) {
            Text("Voice").font(.system(size: 13))
            if job.voices.isEmpty && favorites.list.isEmpty {
                Text(job.voice.isEmpty ? "Choose a voice in Settings, under AI Narration." : "The voice from Settings").font(.system(size: 13)).foregroundStyle(.secondary)
            } else {
                VoicePicker(voice: $job.voice, voices: job.voices, services: VoiceService.usable).frame(maxWidth: 290).onChange(of: job.voice) { job.play(nil) }
                Button { job.playSample() } label: { Label(job.makingSample ? "Making…" : job.playing != nil && job.playing == job.sample ? "Stop" : "Play Sample", systemImage: job.playing != nil && job.playing == job.sample ? "stop.fill" : "play.fill") }
                    .disabled(job.sample == nil || job.makingSample).help(job.speaker == .grok ? "Hear a short sample of this voice. The first time, Grok makes it and charges for about 60 characters. After that it's free." : "Hear a short sample of this voice. Samples cost nothing.")
            }
            Spacer()
        }
        if !job.voiceNote.isEmpty { Text(job.voiceNote).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
    }
}
