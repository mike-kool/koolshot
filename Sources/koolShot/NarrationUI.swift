import AVFoundation
import AppKit
import SwiftUI

/// Whether AI narration is part of this build at all. Set to false and it is gone: no Settings tab, no button, nothing sent anywhere.
enum NarrationFeature { static let included = true }

/// Its own tab in Settings, apart from everything else, and off until the terms are agreed to and it's switched on.
struct NarrationSettings: View {
    @AppStorage("aiTermsAgreed", store: Prefs.defaults) private var agreed = 0
    @AppStorage("aiNarration", store: Prefs.defaults) private var on = false
    @AppStorage("aiProvider", store: Prefs.defaults) private var provider = NarrationPrefs.Provider.deepseek.rawValue
    @State private var model = NarrationPrefs.model
    @AppStorage("aiAddress", store: Prefs.defaults) private var address = ""
    @AppStorage("aiVoice", store: Prefs.defaults) private var voice = ""
    @State private var scriptKey = ""
    @State private var voiceKey = ""
    @State private var hasScript = Secrets.has(.script(NarrationPrefs.provider))
    @State private var hasVoice = Secrets.has(.voice)
    @State private var voices: [Narrator.Voice] = []
    @State private var note = ""
    @State private var loading = false
    @State private var showTerms = false
    /// What Connect found: nil before it's pressed.
    @State private var link: (good: Bool, text: String)?
    @State private var linking = false
    @State private var voiceNote = ""
    @State private var player: AVPlayer?
    @State private var playing = ""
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
                    Picker("Service", selection: Binding(get: { chosen.rawValue }, set: { provider = $0; show(NarrationPrefs.Provider(rawValue: $0) ?? .anthropic) })) { ForEach(NarrationPrefs.Provider.allCases) { Text($0.title).tag($0.rawValue) } }
                    if chosen == .other { TextField("Address", text: $address, prompt: Text("https://example.com/v1")) }
                    HStack {
                        TextField("Model", text: Binding(get: { model }, set: { model = $0; Prefs.defaults.set($0, forKey: chosen.modelKey); link = nil }), prompt: Text(chosen.model.isEmpty ? "The model's name" : chosen.model))
                        if !chosen.models.isEmpty {
                            Menu("Choose") { ForEach(chosen.models, id: \.self) { m in Button(m) { model = m; Prefs.defaults.set(m, forKey: chosen.modelKey); link = nil } } }.fixedSize().accessibilityLabel("Choose a model")
                        }
                    }
                    key("API key", $scriptKey, has: hasScript) { hasScript = Secrets.set(scriptKey, for: .script(chosen)) && !scriptKey.trimmingCharacters(in: .whitespaces).isEmpty; scriptKey = ""; link = nil }
                    HStack(spacing: 8) {
                        Button(linking ? "Connecting…" : "Connect") { connect() }.disabled(!hasScript || linking).help("Asks \(chosen.company) one very short question, to check the key and the model work")
                        if let link {
                            Label(link.text, systemImage: link.good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").font(.caption)
                                .foregroundStyle(link.good ? Color.green : Color.red).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } header: { Text("Writes the script") } footer: {
                    Text(chosen == .other ? "Any service that speaks the same language as OpenAI's chat API. The address must start with https." : "Uses your own \(chosen.company) account. The first model listed is the most capable; the others are faster and cost less. You can type any other model name.").font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    key("ElevenLabs API key", $voiceKey, has: hasVoice) { hasVoice = Secrets.set(voiceKey, for: .voice) && !voiceKey.trimmingCharacters(in: .whitespaces).isEmpty; voiceKey = ""; voices = [] }
                    HStack {
                        Button(loading ? "Loading…" : "Load My Voices") { load() }.disabled(!hasVoice || loading)
                        if !voices.isEmpty {
                            Picker("", selection: $voice) { Text("Choose a voice").tag(""); ForEach(voices) { Text($0.name).tag($0.id) } }.labelsHidden()
                            Button { play() } label: { Label(playing.isEmpty ? "Play Sample" : "Stop", systemImage: playing.isEmpty ? "play.circle" : "stop.circle") }
                                .disabled(sample == nil && playing.isEmpty).help(sample == nil ? "Choose a voice from the list to hear it" : "Plays ElevenLabs' own short recording of this voice. It uses none of your credits.")
                        }
                    }
                    TextField("Voice ID", text: $voice, prompt: Text("Or paste a voice ID"))
                    if !voiceNote.isEmpty { Label(voiceNote, systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green) }
                } header: { Text("Speaks it") } footer: {
                    Text(note.isEmpty ? "Keys are kept in this Mac's Keychain and go only to the service they're for." : note).font(.caption).foregroundStyle(note.isEmpty ? Color.secondary : Color.red)
                }
            }
        }
        .sheet(isPresented: $showTerms) {
            VStack(alignment: .leading, spacing: 12) {
                Text("AI narration terms").font(.title3.weight(.semibold))
                ScrollView { Text(NarrationPrefs.terms).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                HStack { Spacer(); Button("Close") { showTerms = false }.keyboardShortcut(.defaultAction) }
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
        guard let k = Secrets.get(.voice) else { return }
        loading = true; note = ""; voiceNote = ""
        Task {
            do { voices = try await Narrator.voices(key: k); if voices.isEmpty { note = "That account has no voices yet." } else { voiceNote = "Connected. \(voices.count) voice\(voices.count == 1 ? "" : "s") to choose from, each with a sample that costs nothing to play." } } catch { note = error.localizedDescription + " You can still paste a voice ID." }
            loading = false
        }
    }
    /// The recording for the voice that's chosen, if it came from the list.
    private var sample: URL? { voices.first { $0.id == voice }?.sample }
    private func play() {
        player?.pause(); player = nil
        if !playing.isEmpty { playing = ""; return }
        guard let u = sample else { return }
        let p = AVPlayer(url: u)
        player = p; playing = voice
        NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: p.currentItem, queue: .main) { _ in Task { @MainActor in playing = ""; player = nil } }
        p.play()
    }
    private func connect() {
        let p = chosen, name = model.trimmingCharacters(in: .whitespaces)
        let base = p == .other ? address : p.address
        guard let k = Secrets.get(.script(p)) else { return }
        guard !name.isEmpty else { link = (false, "Type or choose a model first."); return }
        guard let url = Narrator.endpoint(base, p.kind, model: name) else { link = (false, "The address must start with https."); return }
        linking = true; link = nil
        Task {
            do { try await Narrator.connect(url: url, p.kind, from: p.company.prefix(1).uppercased() + p.company.dropFirst(), key: k, model: name); link = (true, "Connected. \(p.company.prefix(1).uppercased() + p.company.dropFirst()) answered with \(name).") }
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
    var onDone: (URL, Int) -> Void = { _, _ in }, onClose: () -> Void = {}
    var length: Double { Cuts.length(kept, cuts) }
    var busy: Bool { phase == .reading || phase == .writing || phase == .speaking }
    /// How many characters the voice service will be asked to speak, which is what it charges by.
    var characters: Int { lines.reduce(0) { $0 + $1.text.count } }
    private var run = 0
    /// The voice this narration is spoken in. It starts as the one in Settings and can be changed for each try.
    @Published var voice = NarrationPrefs.voice
    @Published var voices: [Narrator.Voice] = []
    @Published var voiceNote = ""
    /// What is playing now: a voice's sample or the narration just made.
    @Published var playing: URL?
    /// The narration made last, waiting to be kept or made again in another voice.
    private(set) var made: (file: URL, dropped: Int)?
    private var player: AVPlayer?, ended: NSObjectProtocol?
    var voiceName: String { voices.first { $0.id == voice }?.name ?? "the voice from Settings" }
    var sample: URL? { voices.first { $0.id == voice }?.sample }

    /// Asks ElevenLabs which voices the account has, once. Listing them costs nothing.
    func loadVoices() {
        guard voices.isEmpty, NarrationPrefs.on, let key = Secrets.get(.voice) else { return }
        Task {
            do { voices = try await Narrator.voices(key: key); voiceNote = voices.isEmpty ? "That ElevenLabs account has no voices yet." : "" }
            catch { voiceNote = "The list of voices couldn't be loaded, so the voice from Settings is used. " + error.localizedDescription }
        }
    }
    /// Plays a sound, or stops it if it's the one playing.
    func play(_ url: URL?) {
        let same = url == playing
        player?.pause(); player = nil; playing = nil
        if let ended { NotificationCenter.default.removeObserver(ended) }; ended = nil
        guard let url, !same else { return }
        let p = AVPlayer(url: url); player = p; playing = url
        ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: p.currentItem, queue: .main) { [weak self] _ in Task { @MainActor in self?.play(nil) } }
        p.play()
    }
    /// Keeps the narration that was just made.
    func use() { guard let m = made else { return }; play(nil); made = nil; onDone(m.file, m.dropped) }
    /// Throws away a narration that was made and not kept.
    func discard() { play(nil); if let m = made { try? FileManager.default.removeItem(at: m.file) }; made = nil }

    init(asset: AVAsset, marks: [Annotation], kept: ClosedRange<Double>, cuts: [ClosedRange<Double>], duration: Double) {
        self.asset = asset; self.marks = marks; self.kept = kept; self.cuts = cuts; self.duration = duration
        intent = Prefs.defaults.string(forKey: "aiLastIntent") ?? ""
    }
    func write() {
        let want = intent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !want.isEmpty, !busy, NarrationPrefs.on, let key = Secrets.get(.script(NarrationPrefs.provider)), let url = Narrator.endpoint(NarrationPrefs.address, NarrationPrefs.provider.kind, model: NarrationPrefs.model) else { return }
        Prefs.defaults.set(want, forKey: "aiLastIntent")
        run += 1; let mine = run
        phase = .reading; progress = 0
        let model = NarrationPrefs.model, json = NarrationPrefs.provider != .other, kind = NarrationPrefs.provider.kind, who = NarrationPrefs.provider == .other ? "The script service" : NarrationPrefs.provider.company
        Task {
            do {
                let seen = await Narrator.readings(asset, kept: kept, cuts: cuts) { [weak self] p in if self?.run == mine { self?.progress = p } }
                guard run == mine else { return }
                phase = .writing
                let notes = Narrator.notes(readings: seen, marks: marks, kept: kept, cuts: cuts)
                let got = try await Narrator.write(intent: want, notes: notes, length: length, url: url, kind, from: who, key: key, model: model, json: json)
                guard run == mine else { return }
                lines = got; phase = .script
            } catch { if run == mine { phase = .failed(error.localizedDescription) } }
        }
    }
    func speak() {
        let say = lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !say.isEmpty, !busy, NarrationPrefs.on, let key = Secrets.get(.voice) else { return }
        run += 1; let mine = run
        discard()
        phase = .speaking; progress = 0
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("koolShot/narration"), voice = voice
        Task {
            do {
                let made = try await Narrator.speak(say, voice: voice, key: key, kept: kept, cuts: cuts, duration: duration, into: folder) { [weak self] p in if self?.run == mine { self?.progress = p } }
                guard run == mine else { try? FileManager.default.removeItem(at: made.file); return }
                self.made = made; phase = .heard
            } catch { if run == mine { phase = .failed(error.localizedDescription) } }
        }
    }
    func stop() { run += 1; play(nil); if busy { phase = lines.isEmpty ? .intent : .script } }
}

struct NarrationView: View {
    @ObservedObject var job: NarrationJob
    @StateObject private var dictation = Dictation()
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Narrate this recording").font(.title3.weight(.semibold))
            switch job.phase {
            case .intent, .failed:
                Text("Say what the video is for and who it's for. koolShot reads the screen through the recording and asks \(NarrationPrefs.provider == .other ? "the script service" : NarrationPrefs.provider.company) for a script to fit.").font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                TextEditor(text: $job.intent).font(.system(size: 13)).scrollContentBackground(.hidden).padding(.horizontal, 6).padding(.vertical, 9).frame(height: 118)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor))).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(dictation.listening ? Color.red.opacity(0.7) : Color.primary.opacity(0.15)))
                    .accessibilityLabel("What the video is for")
                    .overlay(alignment: .bottomTrailing) { DictateButton(dictation: dictation, text: $job.intent).padding(6) }
                if dictation.listening || !dictation.note.isEmpty {
                    Text(dictation.listening ? "Listening… talk, then click the button again to stop." : dictation.note).font(.caption).foregroundStyle(dictation.listening ? Color.red : Color.orange).fixedSize(horizontal: false, vertical: true)
                }
                if case .failed(let why) = job.phase { Label(why, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12.5)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                Text("Sent to \(NarrationPrefs.provider == .other ? "the script service" : NarrationPrefs.provider.company): what you type here, the text on screen in this recording, and what you drew. Not the video or your sound.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
                    Text(job.phase == .reading ? "Reading the screen through the recording…" : job.phase == .writing ? "Waiting for the script…" : "Making the voice…").font(.system(size: 13)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity)
                Spacer()
                HStack { Spacer(); Button("Stop") { job.stop() } }
            case .script:
                Text("Check the script and change anything. Each line starts at the time beside it.").font(.system(size: 12.5)).foregroundStyle(.secondary)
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
                    }.padding(.vertical, 2)
                }
                voiceRow
                Text("Make Voice sends this script to ElevenLabs: about \(job.characters.formatted()) characters of your credits each time. The video is \(Clip.stamp(job.length)) long.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Cancel") { job.discard(); job.onClose() }.keyboardShortcut(.cancelAction)
                    Button("Write It Again") { job.play(nil); job.phase = .intent }
                    Spacer()
                    Button("Make Voice") { job.speak() }.keyboardShortcut(.defaultAction).disabled(job.lines.isEmpty || job.voice.isEmpty)
                }
            case .heard:
                Text("Listen to it. Keep it, or choose another voice and make it again.").font(.system(size: 12.5)).foregroundStyle(.secondary)
                Spacer()
                VStack(spacing: 12) {
                    Button { job.play(job.made?.file) } label: { Label(job.playing != nil && job.playing == job.made?.file ? "Stop" : "Play the Narration", systemImage: job.playing != nil && job.playing == job.made?.file ? "stop.fill" : "play.fill").padding(.horizontal, 8) }
                        .controlSize(.large)
                    Text("Spoken by \(job.voiceName).").font(.system(size: 13)).foregroundStyle(.secondary)
                    if (job.made?.dropped ?? 0) > 0 { Text("\(job.made?.dropped ?? 0) line\((job.made?.dropped ?? 0) == 1 ? "" : "s") didn't fit before the next one and were left out.").font(.caption).foregroundStyle(.orange) }
                }.frame(maxWidth: .infinity)
                Spacer()
                Text("Making it again in another voice uses about \(job.characters.formatted()) more characters of your ElevenLabs credits.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Cancel") { job.discard(); job.onClose() }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Try Another Voice") { job.play(nil); job.phase = .script }
                    Button("Use This Narration") { job.use() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20).frame(width: 560, height: 420)
        .onChange(of: job.phase) { if job.phase == .script { job.loadVoices() }; if job.phase != .intent { dictation.stop() } }
        .onDisappear { dictation.stop() }
        .onAppear { if job.phase == .script { job.loadVoices() } }
    }
    /// Which voice speaks it, with a sample to hear first. Samples are ElevenLabs' own recordings and cost nothing.
    @ViewBuilder private var voiceRow: some View {
        HStack(spacing: 8) {
            Text("Voice").font(.system(size: 13))
            if job.voices.isEmpty {
                Text(job.voice.isEmpty ? "Choose a voice in Settings, under AI Narration." : "The voice from Settings").font(.system(size: 13)).foregroundStyle(.secondary)
            } else {
                Picker("", selection: $job.voice) {
                    if !job.voices.contains(where: { $0.id == job.voice }) { Text(job.voice.isEmpty ? "Choose a voice" : "The voice from Settings").tag(job.voice) }
                    ForEach(job.voices) { Text($0.name).tag($0.id) }
                }.labelsHidden().frame(maxWidth: 260).accessibilityLabel("Voice").onChange(of: job.voice) { job.play(nil) }
                Button { job.play(job.sample) } label: { Label(job.playing != nil && job.playing == job.sample ? "Stop" : "Play Sample", systemImage: job.playing != nil && job.playing == job.sample ? "stop.fill" : "play.fill") }
                    .disabled(job.sample == nil).help("Hear a short sample of this voice. Samples cost nothing.")
            }
            Spacer()
        }
        if !job.voiceNote.isEmpty { Text(job.voiceNote).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
    }
}
