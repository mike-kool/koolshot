import AVFoundation
import SwiftUI

/// A company that can speak a script. A voice's ID says whose it is: ElevenLabs' are as they come, and Grok's begin with "grok:".
enum VoiceService: String, CaseIterable, Identifiable {
    case elevenlabs, grok
    var id: String { rawValue }
    var title: String { self == .grok ? "Grok (xAI)" : "ElevenLabs" }
    var name: String { self == .grok ? "Grok" : "ElevenLabs" }
    var key: Secrets.Key { self == .grok ? .grokVoice : .voice }
    /// Where the voice used last with this service is remembered.
    var voiceKey: String { "aiVoice-\(rawValue)" }
    /// The voice to begin with. Every Grok account has the same ones; an ElevenLabs account has its own.
    var firstVoice: String { self == .grok ? "grok:eve" : "" }
    private static let mark = "grok:"
    static func of(_ voice: String) -> VoiceService { voice.hasPrefix(mark) ? .grok : .elevenlabs }
    /// The ID as the service itself knows it.
    static func plain(_ voice: String) -> String { voice.hasPrefix(mark) ? String(voice.dropFirst(mark.count)) : voice }
    func full(_ plain: String) -> String { self == .grok ? Self.mark + plain : plain }
    /// What to call a voice before its list has loaded: Grok's IDs are names already, and any other is known by its ID.
    @MainActor static func unlisted(_ voice: String) -> String { of(voice) == .grok ? plain(voice).capitalized : voice == NarrationPrefs.voice ? "Voice from Settings" : "Voice \(voice.prefix(8))" }
    /// The services there's a key for.
    static var usable: Set<VoiceService> { Set(allCases.filter { Secrets.has($0.key) }) }
}
extension Narrator.Voice { var service: VoiceService { .of(id) } }

extension Narrator {
    static let grokHost = "https://api.grok.com/v1"
    static func grokSpeechRequest(_ text: String, voice: String, key: String) -> URLRequest? {
        guard !voice.isEmpty, voice.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) }) else { return nil }
        var r = URLRequest(url: URL(string: grokHost + "/tts")!, timeoutInterval: 120)
        r.httpMethod = "POST"
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["text": text, "voice_id": voice, "language": "auto", "output_format": ["codec": "mp3", "sample_rate": 44100, "bit_rate": 128000]])
        return r
    }
    static func grokVoicesRequest(key: String) -> URLRequest {
        var r = URLRequest(url: URL(string: grokHost + "/tts/voices")!, timeoutInterval: 60)
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return r
    }

    // Grok has no ready-made samples, so the first time one is played it's made, and then kept.
    nonisolated(unsafe) static var samples = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("koolShot/voices")
    /// Where a voice's sample is: ElevenLabs' own recording on the web, or the file here that Grok's is kept in, made or not. Nil if there can't be one.
    @MainActor static func sample(of voice: String, in voices: [Voice]) -> URL? {
        guard VoiceService.of(voice) == .grok else { return VoiceFavorites.shared.find(voice, in: voices)?.sample }
        let id = VoiceService.plain(voice)
        return grokSpeechRequest("", voice: id, key: "") == nil ? nil : samples.appendingPathComponent("grok-\(id).mp3")
    }
    /// Makes the sample if it's one that has to be made and hasn't been.
    @MainActor static func prepareSample(of voice: String, in voices: [Voice]) async throws {
        guard let u = sample(of: voice, in: voices), u.isFileURL, !FileManager.default.fileExists(atPath: u.path) else { return }
        guard let key = Secrets.get(.grokVoice) else { throw Problem("Playing this sample needs your Grok key.") }
        let name = VoiceFavorites.shared.find(voice, in: voices)?.name, text = (name.map { "Hi, I'm \($0). " } ?? "Hello. ") + "This is how your narration will sound."
        guard let r = grokSpeechRequest(text, voice: VoiceService.plain(voice), key: key) else { return }
        let (data, _) = try await costed(r, from: VoiceService.grok.name)
        Usage.shared.add(characters: text.count)
        guard !data.isEmpty else { throw Problem("Grok sent back a sample that couldn't be played.") }
        try FileManager.default.createDirectory(at: samples, withIntermediateDirectories: true)
        try data.write(to: u, options: .atomic)
    }
}
