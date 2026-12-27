import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Music and sound effects to go under a narration. Each is made only if it's chosen, and each becomes a sound of its own in the recording.
@MainActor
enum BackingPrefs {
    static var music: Bool { get { Prefs.defaults.bool(forKey: "aiMusic") } set { Prefs.defaults.set(newValue, forKey: "aiMusic") } }
    static var effects: Bool { get { Prefs.defaults.bool(forKey: "aiEffects") } set { Prefs.defaults.set(newValue, forKey: "aiEffects") } }
    static let style = "Calm, modern electronic music with a light beat"
    static let styles = [("Calm", style), ("Upbeat", "Upbeat, friendly acoustic pop with claps"), ("Corporate", "Warm, confident corporate background music with piano and soft drums"),
                         ("Lo-fi", "Relaxed lo-fi hip hop with mellow keys"), ("Cinematic", "Slow cinematic build with strings, hopeful"), ("Techy", "Minimal, driving synth music for a product demo")]
    /// How loud the music starts out, so the voice stays on top. It can be changed on its own row afterwards.
    static let musicVolume = 0.18, effectsVolume = 0.6
}

/// The kinds of sound that can be added to a recording, in the order they're added. The ending goes on the file's name, so each keeps its name when it's opened again.
enum AddedSound: String, CaseIterable {
    case narration, music, effects
    var ending: String { self == .narration ? Narrator.suffix : self == .music ? "-withmusic" : "-witheffects" }
    var title: String { self == .narration ? "Narration" : self == .music ? "Music" : "Sound effects" }
    @MainActor var edit: SoundEdit {
        switch self {
        case .narration: SoundEdit()
        case .music: SoundEdit(volume: BackingPrefs.musicVolume, fadeIn: true, fadeOut: true)
        case .effects: SoundEdit(volume: BackingPrefs.effectsVolume)
        }
    }
    /// The last sound added to a file with this name, and the name before it was added.
    static func last(in name: String) -> (kind: AddedSound, before: String)? {
        allCases.first { name.hasSuffix($0.ending) }.map { ($0, String(name.dropLast($0.ending.count))) }
    }
    /// Everything at the end of a name that says which sounds are in it.
    static func endings(of name: String) -> String {
        var rest = name, out = ""
        while let l = last(in: rest) { out = l.kind.ending + out; rest = l.before }
        return (["-both", "-microphone", "-computer"].first { rest.hasSuffix($0) } ?? "") + out
    }
}

extension Narrator {
    struct Effect: Equatable, Identifiable { var id = UUID(); var start: Double; var text: String; var seconds = 1.5
        static func == (a: Effect, b: Effect) -> Bool { a.start == b.start && a.text == b.text && a.seconds == b.seconds } }
    static let mostEffects = 8
    /// ElevenLabs charges effects by the second.
    static let effectCredits = 40.0

    /// What the script service is asked for besides the lines, when music or effects are wanted.
    static func extraPrompt(music: Bool, effects: Bool) -> String {
        var s = ""
        if music { s += "\nAlso put \"music\" beside \"lines\": one short description of instrumental background music that suits the video, naming mood and instruments and no artist or song." }
        if effects { s += "\nAlso put \"effects\" beside \"lines\": a list like [{\"start\":2.5,\"text\":\"soft interface click\",\"seconds\":1}], with at most 5 short, subtle sound effects at moments that deserve one, each 0.5 to 3 seconds. Describe the sound itself. An empty list is fine." }
        return s
    }
    /// The music and effects in an answer. Neither is needed for a script to be used, so anything odd is left out.
    static func extras(from content: String, length: Double) -> (music: String?, effects: [Effect]) {
        guard let a = content.firstIndex(of: "{"), let b = content.lastIndex(of: "}"), a < b,
              let top = try? JSONSerialization.jsonObject(with: Data(content[a...b].utf8)) as? [String: Any] else { return (nil, []) }
        let music = (top["music"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = (top["effects"] as? [[String: Any]] ?? []).compactMap { e -> Effect? in
            guard let t = (e["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, let s = (e["start"] as? NSNumber)?.doubleValue, s >= 0, s < length - 0.3 else { return nil }
            return Effect(start: (s * 10).rounded() / 10, text: String(t.prefix(200)), seconds: min(max((e["seconds"] as? NSNumber)?.doubleValue ?? 1.5, 0.5), 5))
        }
        return (music?.isEmpty == false ? String(music!.prefix(400)) : nil, Array(list.sorted { $0.start < $1.start }.prefix(mostEffects)))
    }

    private static func making(_ path: String, _ body: [String: Any], key: String, wait: Double) -> URLRequest {
        var r = URLRequest(url: URL(string: voiceHost + path + "?output_format=mp3_44100_128")!, timeoutInterval: wait)
        r.httpMethod = "POST"
        r.setValue(key, forHTTPHeaderField: "xi-api-key")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return r
    }
    static func musicRequest(_ style: String, seconds: Double, key: String) -> URLRequest {
        // Three seconds to ten minutes is what can be asked for. Music for a longer video starts over.
        making("/music", ["prompt": style, "music_length_ms": Int(min(max(seconds, 3), 600) * 1000), "model_id": "music_v2_5", "force_instrumental": true], key: key, wait: 600)
    }
    static func effectRequest(_ e: Effect, key: String) -> URLRequest {
        making("/sound-generation", ["text": e.text, "duration_seconds": min(max(e.seconds, 0.5), 30), "model_id": "eleven_text_to_sound_v3"], key: key, wait: 120)
    }
    /// Asks for a sound, and says plainly when the key or the plan doesn't include making that kind.
    private static func make(_ r: URLRequest, _ what: String, into folder: URL) async throws -> (url: URL, length: Double, cost: Int?) {
        let (data, code, cost) = try await send(r)
        guard (200..<300).contains(code) else {
            if [401, 402, 403].contains(code) { throw Problem("Your ElevenLabs key or plan doesn't allow \(what). Give the key access to it in ElevenLabs, or check your plan.") }
            if code == 429 { throw Problem("ElevenLabs says you've reached your limit. Check your credits there.") }
            throw Problem("ElevenLabs couldn't make the \(what) (\(code)). Try describing it differently.")
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let kind = data.starts(with: Data("RIFF".utf8)) ? "wav" : "mp3", u = folder.appendingPathComponent("made-\(UUID().uuidString).\(kind)")
        try data.write(to: u)
        let long = (try? await AVURLAsset(url: u).load(.duration).seconds) ?? 0
        guard long > 0 else { try? FileManager.default.removeItem(at: u); throw Problem("ElevenLabs sent back \(what) that couldn't be played.") }
        return (u, long, cost)
    }

    /// Lays a piece of music under everything that will be saved. It carries on across parts that are cut out, and starts over if it's shorter than the video.
    static func lay(music file: URL, kept: ClosedRange<Double>, cuts: [ClosedRange<Double>], duration: Double, into folder: URL) async throws -> URL {
        let a = AVURLAsset(url: file)
        guard let t = try await a.loadTracks(withMediaType: .audio).first else { throw Problem("That file has no sound in it.") }
        let long = try await a.load(.duration).seconds
        guard long > 0.5 else { throw Problem("That music is too short to use.") }
        var parts: [(AVAssetTrack, Double, Double, Double)] = [], from = 0.0
        for s in Cuts.segments(kept, cuts) {
            var at = s.lowerBound
            while s.upperBound - at > 0.01 {
                let n = min(s.upperBound - at, long - from)
                parts.append((t, from, n, at)); at += n; from += n
                if long - from < 0.01 { from = 0 }
            }
        }
        return try await mix(parts, duration: duration, named: "music", into: folder)
    }
    /// One sound file as long as the recording, with each part at its place.
    private static func mix(_ parts: [(track: AVAssetTrack, from: Double, length: Double, at: Double)], duration: Double, named: String, into folder: URL) async throws -> URL {
        let comp = AVMutableComposition()
        guard let to = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CocoaError(.fileWriteUnknown) }
        func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 44100) }
        for p in parts { try to.insertTimeRange(CMTimeRange(start: time(p.from), duration: time(p.length)), of: p.track, at: time(p.at)) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let out = folder.appendingPathComponent("\(named)-\(UUID().uuidString).m4a")
        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetAppleM4A) else { throw CocoaError(.fileWriteUnknown) }
        session.timeRange = CMTimeRange(start: .zero, duration: time(duration))
        try await session.export(to: out, as: .m4a)
        return out
    }
    static func makeMusic(_ style: String, key: String, kept: ClosedRange<Double>, cuts: [ClosedRange<Double>], duration: Double, into folder: URL, used: @MainActor (Int?) -> Void) async throws -> URL {
        let m = try await make(musicRequest(style, seconds: Cuts.length(kept, cuts), key: key), "music", into: folder)
        defer { try? FileManager.default.removeItem(at: m.url) }
        await used(m.cost)
        return try await lay(music: m.url, kept: kept, cuts: cuts, duration: duration, into: folder)
    }
    static func makeEffects(_ list: [Effect], key: String, kept: ClosedRange<Double>, cuts: [ClosedRange<Double>], duration: Double, into folder: URL, used: @MainActor (Int) -> Void) async throws -> URL {
        // The asset is held on to: a track is no use once its asset is gone.
        var made: [(url: URL, asset: AVURLAsset, track: AVAssetTrack, start: Double, length: Double)] = []
        defer { made.forEach { try? FileManager.default.removeItem(at: $0.url) } }
        let list = list.sorted { $0.start < $1.start }
        for (i, e) in list.enumerated() {
            let m = try await make(effectRequest(e, key: key), "sound effects", into: folder)
            await used(m.cost ?? Int((e.seconds * effectCredits).rounded(.up)))
            let a = AVURLAsset(url: m.url)
            guard let t = try await a.loadTracks(withMediaType: .audio).first else { try? FileManager.default.removeItem(at: m.url); continue }
            // One that's still sounding when the next begins gives way to it.
            let room = i + 1 < list.count ? max(0.2, list[i + 1].start - e.start - 0.16) : .infinity
            made.append((m.url, a, t, e.start, min(m.length, e.seconds + 0.5, room)))
        }
        let spots = place(made.map { ($0.start, $0.length) }, kept: kept, cuts: cuts)
        let parts = zip(made, spots).compactMap { m, at in at.map { (m.track, 0.0, min(m.length, kept.upperBound - $0), $0) } }
        guard !parts.isEmpty else { throw Problem("None of the sound effects fit in the video.") }
        let out = try await mix(parts, duration: duration, named: "effects", into: folder)
        withExtendedLifetime(made) {}
        return out
    }
}

/// The music and effects part of the AI Narration settings.
struct BackingSettings: View {
    @AppStorage("aiMusic", store: Prefs.defaults) private var music = false
    @AppStorage("aiEffects", store: Prefs.defaults) private var effects = false
    var body: some View {
        Section {
            Toggle("Suggest background music", isOn: $music)
            Toggle("Suggest sound effects", isOn: $effects)
            VStack(alignment: .leading, spacing: 4) {
                Text("Music and sound effects are always made by ElevenLabs, whoever speaks. That key needs access to:").font(.caption.weight(.semibold))
                Text("•  Text to Speech and Voices, if ElevenLabs speaks\n•  Music, for background music (a paid ElevenLabs plan)\n•  Sound Effects, for effects\n•  User, to show your balance here").font(.caption).foregroundStyle(.secondary)
            }.fixedSize(horizontal: false, vertical: true)
        } header: { Text("Music and sound effects") } footer: {
            Text("These are the starting choices; you can change them for each narration, or use a music file of your own instead. Voice, music and effects each get their own sound row, so you can mute, fade or change one without touching the others.").font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
