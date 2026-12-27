import AVFoundation
import AppKit
import Security

/// AI narration: an AI service writes a voiceover for a recording from what's on screen and what the person says it's for,
/// and a voice service speaks it. It is off until turned on in Settings, uses the person's own accounts, and is the only
/// part of koolShot that sends anything about a recording to another company.
@MainActor
enum NarrationPrefs {
    static let termsVersion = 1
    static let terms = """
    1. It's optional. koolShot works without AI narration, and it stays off until you turn it on here.

    2. What is sent. When you press Write Script, koolShot sends the script service you chose (Anthropic, Google, OpenAI, DeepSeek or another you name): the text it can read on screen in that recording, a list of what you drew and when, and what you typed about the video. When you press Make Voice, it sends the script to the voice service you chose (ElevenLabs, or xAI, which makes Grok), and, if you chose them, the descriptions of the music and sound effects to ElevenLabs. Playing a sample of a Grok voice sends one short greeting to xAI. The video itself and your own sound are not sent.

    3. Who receives it. Those companies do, under their own terms and privacy policies. koolShot's maker never receives your recording, your script or your keys.

    4. Your accounts. You use your own keys and pay those companies for what you use. Your keys are kept in this Mac's Keychain, and each key goes only to the company it's for.

    5. Look before you send. Don't use AI narration on a recording that shows passwords, customer data or anything you aren't allowed to share. Blur it first, or leave this off.

    6. Check what comes back. Scripts and voices are made by AI and can be wrong. You are responsible for what you publish, and for having the right to use the voice and any music you choose.

    7. No promises. AI narration is provided as it is, with no warranty.
    """
    static var agreed: Bool {
        get { Prefs.defaults.integer(forKey: "aiTermsAgreed") >= termsVersion }
        set { Prefs.defaults.set(newValue ? termsVersion : 0, forKey: "aiTermsAgreed"); if !newValue { Prefs.defaults.set(false, forKey: "aiNarration") } }
    }
    /// On only when it has been switched on and the terms are agreed to.
    static var on: Bool {
        get { NarrationFeature.included && agreed && Prefs.defaults.bool(forKey: "aiNarration") }
        set { Prefs.defaults.set(newValue && agreed, forKey: "aiNarration") }
    }
    enum Provider: String, CaseIterable, Identifiable {
        case anthropic, google, openai, deepseek, other
        /// How a service is spoken to: Anthropic's Messages API, Google's Gemini API, or the chat format OpenAI began and many others use.
        enum Kind { case anthropic, gemini, chat }
        var id: String { rawValue }
        private var n: Int { Self.allCases.firstIndex(of: self)! }
        var title: String { ["Claude (Anthropic)", "Gemini (Google)", "OpenAI", "DeepSeek", "Another service"][n] }
        var company: String { ["Anthropic", "Google", "OpenAI", "DeepSeek", "the service"][n] }
        var kind: Kind { [.anthropic, .gemini, .chat, .chat, .chat][n] }
        var address: String { ["https://api.anthropic.com/v1", "https://generativelanguage.googleapis.com/v1beta", "https://api.openai.com/v1", "https://api.deepseek.com", ""][n] }
        /// Models to pick from, the one used to begin with first. Any other name can be typed.
        var models: [String] {
            [["claude-opus-5-6", "claude-fable-5-2", "claude-sonnet-5-6", "claude-haiku-5-5"], ["gemini-pro-latest", "gemini-flash-latest"],
             ["gpt-6.3-astra", "gpt-6-luna"], ["deepseek-v4-pro", "deepseek-flash"], []][n]
        }
        var model: String { models.first ?? "" }
        var modelKey: String { self == .deepseek ? "aiModel" : "aiModel-\(rawValue)" }
    }
    /// The service chosen. Before one is chosen it's Claude, unless a key was saved back when DeepSeek was the first choice.
    static var provider: Provider {
        Provider(rawValue: Prefs.defaults.string(forKey: "aiProvider") ?? "") ?? (Secrets.has(.script(.deepseek)) ? .deepseek : .anthropic)
    }
    static var model: String { model(for: provider) }
    static func model(for p: Provider) -> String { let m = (Prefs.defaults.string(forKey: p.modelKey) ?? "").trimmingCharacters(in: .whitespaces); return m.isEmpty ? p.model : m }
    static var address: String { address(for: provider) }
    static func address(for p: Provider) -> String { p == .other ? (Prefs.defaults.string(forKey: "aiAddress") ?? "") : p.address }
    /// The services that can write a script now: each has its own key, a model, and somewhere to send to.
    static var writers: [Provider] { Provider.allCases.filter { Secrets.has(.script($0)) && !model(for: $0).isEmpty && Narrator.endpoint(address(for: $0), $0.kind, model: model(for: $0)) != nil } }
    /// The one a narration begins with: the one in Settings, or another with a key if that one has none.
    static var firstWriter: Provider? { let w = writers; return w.contains(provider) ? provider : w.first }
    /// The voice a narration begins with, chosen the same way. Empty if there's none that can be used.
    static var firstVoice: String {
        let can = VoiceService.usable
        if !VoiceService.plain(voice).isEmpty, can.contains(.of(voice)) { return voice }
        for s in VoiceService.allCases where can.contains(s) {
            let v = Prefs.defaults.string(forKey: s.voiceKey) ?? VoiceFavorites.shared.list.first { $0.service == s }?.id ?? s.firstVoice
            if !VoiceService.plain(v).isEmpty { return v }
        }
        return ""
    }
    static var voice: String { Prefs.defaults.string(forKey: "aiVoice") ?? "" }
    /// Ready when it's on, and there's a service with a key to write the script and one with a voice to speak it.
    static var ready: Bool { on && firstWriter != nil && !firstVoice.isEmpty }
}

/// The person's keys for the two services, in the Mac's Keychain. They are never written to settings, projects or logs.
enum Secrets {
    /// One key for the voice, and one for each script service, so a key only ever goes to the company it's for.
    struct Key { let rawValue: String
        static let voice = Key(rawValue: "voice")
        static let grokVoice = Key(rawValue: "voice-grok")
        static func script(_ p: NarrationPrefs.Provider) -> Key { Key(rawValue: p == .deepseek ? "script" : "script-\(p.rawValue)") }
    }
    nonisolated(unsafe) static var service = "com.mikekool.koolshot.ai"
    private static func query(_ k: Key) -> [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: k.rawValue] }
    static func get(_ k: Key) -> String? {
        var q = query(k); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    /// Only looks whether it's there; the key itself isn't read. An empty one is never saved.
    static func has(_ k: Key) -> Bool { SecItemCopyMatching(query(k) as CFDictionary, nil) == errSecSuccess }
    /// An empty value removes it. Returns whether it worked.
    @discardableResult static func set(_ value: String, for k: Key) -> Bool {
        SecItemDelete(query(k) as CFDictionary)
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return true }
        var q = query(k); q[kSecValueData as String] = Data(v.utf8)
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}

enum Narrator {
    struct Line: Equatable, Identifiable { var id = UUID(); var start: Double; var text: String
        static func == (a: Line, b: Line) -> Bool { a.start == b.start && a.text == b.text } }
    struct Voice: Equatable, Identifiable {
        let id: String; let name: String
        /// ElevenLabs' own short recording of the voice. Playing it uses none of the person's credits.
        var sample: URL? = nil
    }
    struct Problem: LocalizedError { let errorDescription: String?; init(_ s: String) { errorDescription = s } }
    /// Words spoken per second, for fitting a script to a video.
    static let pace = 2.5
    /// Swapped in checks, so nothing is ever sent.
    /// The last part is what ElevenLabs says the request cost, in credits.
    nonisolated(unsafe) static var send: (URLRequest) async throws -> (Data, Int, Int?) = { r in
        let (d, resp) = try await URLSession.shared.data(for: r)
        let h = resp as? HTTPURLResponse
        return (d, h?.statusCode ?? 0, h?.value(forHTTPHeaderField: "character-cost").flatMap(Double.init).map { Int($0.rounded(.up)) })
    }

    /// Where a script request goes. Only a secure web address is used.
    static func endpoint(_ base: String, _ kind: NarrationPrefs.Provider.Kind = .chat, model: String = "") -> URL? {
        guard let u = URL(string: base.trimmingCharacters(in: .whitespaces)), u.scheme == "https", u.host != nil else { return nil }
        switch kind {
        case .chat: return u.path.hasSuffix("/chat/completions") ? u : u.appendingPathComponent("chat/completions")
        case .anthropic: return u.appendingPathComponent("messages")
        case .gemini:
            // A model's name is letters, digits, dots and dashes. Anything else isn't put into an address.
            guard !model.isEmpty, model.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-._".contains($0)) }) else { return nil }
            return URL(string: u.absoluteString + "/models/\(model):generateContent")
        }
    }
    private static func answer(_ r: URLRequest, from who: String) async throws -> Data { try await costed(r, from: who).0 }
    static func costed(_ r: URLRequest, from who: String) async throws -> (Data, Int?) {
        let (data, code, cost) = try await send(r)
        guard (200..<300).contains(code) else {
            let said = String(data: data.prefix(300), encoding: .utf8) ?? ""
            // Grok answers a wrong key with an ordinary error, and quotes part of the key in it.
            if who == VoiceService.grok.name {
                if code == 400, said.localizedCaseInsensitiveContains("api key") { throw Problem("Grok didn't accept the key. Check it in Settings, under AI Narration.") }
                if code == 402 || code == 403 { throw Problem("Grok wouldn't do that with this key. Check that your xAI account has credit, and that the key is allowed to use voices.") }
            }
            throw Problem(code == 401 || code == 403 ? "\(who) didn't accept the key. Check it in Settings, under AI Narration." : code == 429 ? "\(who) says you've reached your limit. Check your plan or credits there." : "\(who) answered with an error (\(code)). \(said)")
        }
        return (data, cost)
    }

    // MARK: What happens in the recording

    /// What a mark is called when it's described to the script service.
    static func describe(_ m: Annotation) -> String {
        switch m.tool {
        case .text: "the words “\(m.text.prefix(80))” are written on screen"
        case .counter: "step number \(m.number) is marked"
        case .zoom: "the video zooms in on a detail"
        case .blur: "part of the screen is blurred"
        case .spotlight: "part of the screen is spotlit"
        default: "\(["a", "e", "i", "o", "u"].contains(m.tool.title.lowercased().prefix(1)) ? "an" : "a") \(m.tool.title.lowercased()) is drawn"
        }
    }
    /// The recording in words: what could be read on screen at moments through it, and what was drawn. Times are those of the saved video.
    static func notes(readings: [(at: Double, text: String)], marks: [Annotation], kept: ClosedRange<Double>, cuts: [ClosedRange<Double>]) -> String {
        var events: [(Double, String)] = []
        var seen = Set<String>()
        for r in readings {
            // Only what's new since the last look, so a page that stays put is described once.
            let fresh = r.text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count > 2 && !seen.contains($0) }
            fresh.forEach { seen.insert($0) }
            if !fresh.isEmpty { events.append((r.at, "on screen: " + fresh.prefix(14).map { String($0.prefix(90)) }.joined(separator: " | "))) }
        }
        for m in marks where m.tool != .camera && !m.hidden {
            guard let s = m.span else { continue }
            let from = max(s.lowerBound, kept.lowerBound)
            guard from < kept.upperBound, s.upperBound > kept.lowerBound, !cuts.contains(where: { $0.lowerBound <= from && s.upperBound <= $0.upperBound }) else { continue }
            events.append((Cuts.saved(from, kept, cuts), describe(m)))
        }
        return events.sorted { $0.0 < $1.0 }.map { "[\(Int($0.0) / 60):\(String(format: "%02d", Int($0.0) % 60))] \($0.1)" }.joined(separator: "\n")
    }
    /// Reads the screen at moments through what will be saved. Nothing leaves the Mac here.
    static func readings(_ asset: AVAsset, kept: ClosedRange<Double>, cuts: [ClosedRange<Double>], progress: @escaping @MainActor (Double) -> Void) async -> [(at: Double, text: String)] {
        let length = Cuts.length(kept, cuts), every = max(2, length / 20), count = max(1, Int((length / every).rounded(.up)))
        let g = AVAssetImageGenerator(asset: asset)
        g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 1920, height: 1920)
        g.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600); g.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)
        var out: [(Double, String)] = []
        for i in 0..<count {
            let t = min(Double(i) * every, max(0, length - 0.05))
            if let image = try? await g.image(at: CMTime(seconds: Cuts.source(t, kept, cuts), preferredTimescale: 600)).image,
               let text = try? await Task.detached(operation: { try recognizeText(in: image) }).value { out.append((t, text)) }
            await progress(Double(i + 1) / Double(count))
        }
        return out
    }

    // MARK: The script

    /// What the script service is told: how to answer, and what the video is.
    static func prompts(intent: String, notes: String, length: Double, extra: String = "") -> (system: String, user: String) {
        ("""
        You write the voiceover for a screen recording. Answer with JSON only, in this shape: {"lines":[{"start":0,"text":"..."}]}
        "start" is the second of the video at which a line begins. Rules: spoken at about \(pace) words a second, each line must be finished before the next one starts; nothing may run past \(Int(length)) seconds; leave pauses where nothing needs saying; plain sentences to be spoken aloud, with no markup, headings or stage directions; say what is being shown and why it matters, and don't read the screen out word for word.
        """ + extra, "What this video is for:\n\(intent)\n\nIt is \(Int(length.rounded())) seconds long. What happens in it:\n\(notes.isEmpty ? "(nothing could be read on screen)" : notes)")
    }
    static func scriptRequest(to url: URL, _ kind: NarrationPrefs.Provider.Kind = .chat, key: String, model: String, intent: String, notes: String, length: Double, json: Bool, extra: String = "") -> URLRequest {
        // The newest models think before they answer, so they're given time.
        var r = URLRequest(url: url, timeoutInterval: 300)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (system, user) = prompts(intent: intent, notes: notes, length: length, extra: extra)
        var body: [String: Any]
        switch kind {
        case .chat:
            r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            body = ["model": model, "messages": [["role": "system", "content": system], ["role": "user", "content": user]]]
            if json { body["response_format"] = ["type": "json_object"] }
        case .anthropic:
            r.setValue(key, forHTTPHeaderField: "x-api-key")
            r.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            body = ["model": model, "max_tokens": 16000, "system": system, "messages": [["role": "user", "content": user]]]
        case .gemini:
            r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            body = ["systemInstruction": ["parts": [["text": system]]], "contents": [["role": "user", "parts": [["text": user]]]], "generationConfig": ["responseMimeType": "application/json"]]
        }
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return r
    }
    /// The smallest question a script service can be asked, to find out whether the key and the model work.
    static func connectRequest(to url: URL, _ kind: NarrationPrefs.Provider.Kind = .chat, key: String, model: String) -> URLRequest {
        var r = URLRequest(url: url, timeoutInterval: 60)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let ask = "Reply with the word OK."
        let body: [String: Any]
        switch kind {
        case .chat:
            r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            body = ["model": model, "messages": [["role": "user", "content": ask]]]
        case .anthropic:
            r.setValue(key, forHTTPHeaderField: "x-api-key")
            r.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            body = ["model": model, "max_tokens": 64, "messages": [["role": "user", "content": ask]]]
        case .gemini:
            r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            body = ["contents": [["role": "user", "parts": [["text": ask]]]]]
        }
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return r
    }
    /// Asks that question. It comes back without an error only if the service took the key and the model.
    static func connect(url: URL, _ kind: NarrationPrefs.Provider.Kind = .chat, from who: String = "The script service", key: String, model: String, used: @MainActor (Tokens) -> Void = { _ in }) async throws {
        let data = try await answer(connectRequest(to: url, kind, key: key, model: model), from: who)
        if let t = Tokens(in: data, kind) { await used(t) }
    }
    /// The words in a service's answer, whichever service it was.
    static func content(of data: Data, _ kind: NarrationPrefs.Provider.Kind, from who: String) throws -> String {
        let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        var text: String?
        switch kind {
        case .chat: text = (((top?["choices"] as? [[String: Any]])?.first)?["message"] as? [String: Any])?["content"] as? String
        case .anthropic:
            if top?["stop_reason"] as? String == "refusal" { throw Problem("\(who) declined to write this script. Try wording what the video is for differently, or pick another model.") }
            if top?["stop_reason"] as? String == "max_tokens" { throw Problem("\(who) ran out of room before finishing the script. Try again, or pick another model.") }
            text = (top?["content"] as? [[String: Any]])?.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        case .gemini:
            let first = (top?["candidates"] as? [[String: Any]])?.first
            if first == nil, let why = (top?["promptFeedback"] as? [String: Any])?["blockReason"] as? String { throw Problem("\(who) declined to write this script (\(why)). Try wording what the video is for differently.") }
            text = ((first?["content"] as? [String: Any])?["parts"] as? [[String: Any]])?.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
        }
        guard let text, !text.isEmpty else { throw Problem("\(who)'s answer couldn't be read.") }
        return text
    }
    /// The lines in an answer, in order, each given room to be spoken, and none past the end.
    static func lines(from content: String, length: Double) throws -> [Line] {
        guard let a = content.firstIndex(of: "{"), let b = content.lastIndex(of: "}"), a < b,
              let top = try? JSONSerialization.jsonObject(with: Data(content[a...b].utf8)) as? [String: Any], let raw = top["lines"] as? [[String: Any]] else {
            throw Problem("The script service answered, but not with a script. Try again, or try another model.")
        }
        var out: [Line] = [], free = 0.0
        for l in raw.sorted(by: { (($0["start"] as? NSNumber)?.doubleValue ?? 0) < (($1["start"] as? NSNumber)?.doubleValue ?? 0) }) {
            let text = ((l["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let start = max((l["start"] as? NSNumber)?.doubleValue ?? 0, free)
            guard start < length - 0.5 else { break }
            out.append(Line(start: (start * 10).rounded() / 10, text: text))
            free = start + spoken(text) + 0.2
        }
        guard !out.isEmpty else { throw Problem("The script came back empty. Say more about what the video is for, and try again.") }
        return out
    }
    /// About how long a line takes to say.
    static func spoken(_ text: String) -> Double { Double(text.split(whereSeparator: { $0 == " " || $0 == "\n" }).count) / pace }
    static func write(intent: String, notes: String, length: Double, url: URL, _ kind: NarrationPrefs.Provider.Kind = .chat, from who: String = "The script service", key: String, model: String, json: Bool, music: Bool = false, effects: Bool = false, used: @MainActor (Tokens) -> Void = { _ in }) async throws -> (lines: [Line], music: String?, effects: [Effect]) {
        let data = try await answer(scriptRequest(to: url, kind, key: key, model: model, intent: intent, notes: notes, length: length, json: json, extra: extraPrompt(music: music, effects: effects)), from: who)
        // Counted before the script is read: the service charges for an answer that turns out to be no use, too.
        if let t = Tokens(in: data, kind) { await used(t) }
        let said = try content(of: data, kind, from: who), more = extras(from: said, length: length)
        return (try lines(from: said, length: length), music ? more.music : nil, effects ? more.effects : [])
    }

    // MARK: The voice

    static let voiceHost = "https://api.elevenlabs.io/v1"
    static func voicesRequest(key: String) -> URLRequest {
        var r = URLRequest(url: URL(string: voiceHost + "/voices")!, timeoutInterval: 60)
        r.setValue(key, forHTTPHeaderField: "xi-api-key")
        return r
    }
    /// An address for a sample, only if it's a secure one.
    static func secure(_ s: String?) -> URL? { s.flatMap { URL(string: $0) }.flatMap { $0.scheme == "https" && $0.host != nil ? $0 : nil } }
    static func voices(_ service: VoiceService = .elevenlabs, key: String) async throws -> [Voice] {
        let data = try await answer(service == .grok ? grokVoicesRequest(key: key) : voicesRequest(key: key), from: service.name)
        guard let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let list = top["voices"] as? [[String: Any]] else { throw Problem("The list of voices from \(service.name) couldn't be read.") }
        return list.compactMap { v in (v["voice_id"] as? String).map {
            Voice(id: service.full($0), name: (v["name"] as? String) ?? $0, sample: secure(v["preview_url"] as? String))
        } }.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }
    static func balanceRequest(key: String) -> URLRequest {
        var r = URLRequest(url: URL(string: voiceHost + "/user/subscription")!, timeoutInterval: 60)
        r.setValue(key, forHTTPHeaderField: "xi-api-key")
        return r
    }
    /// How many credits the account has left. A key can be allowed to speak but not to see this.
    static func balance(key: String) async throws -> Balance {
        let (data, code, _) = try await send(balanceRequest(key: key))
        if code == 401 || code == 403 { throw Problem("This key isn't allowed to see your balance. To show it here, give the key access to read your user details in ElevenLabs. Narration works without it.") }
        guard (200..<300).contains(code), let b = Balance(data) else { throw Problem("ElevenLabs' answer about your balance couldn't be read.") }
        return b
    }
    static func speechRequest(_ text: String, voice: String, key: String) -> URLRequest? {
        if VoiceService.of(voice) == .grok { return grokSpeechRequest(text, voice: VoiceService.plain(voice), key: key) }
        // A voice ID is letters and digits. Anything else isn't put into an address.
        guard !voice.isEmpty, voice.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              let u = URL(string: voiceHost + "/text-to-speech/\(voice)?output_format=mp3_44100_128") else { return nil }
        var r = URLRequest(url: u, timeoutInterval: 120)
        r.httpMethod = "POST"
        r.setValue(key, forHTTPHeaderField: "xi-api-key")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("audio/mpeg", forHTTPHeaderField: "Accept")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["text": text, "model_id": "eleven_multilingual_v2"])
        return r
    }
    /// Where each spoken line goes in the recording's own time: where the script asks, after the line before it, and never across a part that's cut out.
    static func place(_ lines: [(start: Double, length: Double)], kept: ClosedRange<Double>, cuts: [ClosedRange<Double>]) -> [Double?] {
        var free = kept.lowerBound
        let gone = Cuts.tidy(cuts, in: kept)
        return lines.map { l in
            var at = max(Cuts.source(l.start, kept, gone), free)
            while let c = gone.first(where: { at < $0.upperBound && at + l.length > $0.lowerBound }) { at = c.upperBound }
            guard at + min(l.length, 0.5) <= kept.upperBound else { return nil }
            free = at + l.length + 0.15
            return at
        }
    }

    /// Speaks each line and lays them out as one sound file as long as the recording. Returns it with how many lines didn't fit.
    static func speak(_ lines: [Line], voice: String, key: String, kept: ClosedRange<Double>, cuts: [ClosedRange<Double>], duration: Double, into folder: URL,
                      used: @MainActor (Int) -> Void = { _ in }, progress: @escaping @MainActor (Double) -> Void) async throws -> (file: URL, dropped: Int) {
        let fm = FileManager.default, who = VoiceService.of(voice).name
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var parts: [(url: URL, start: Double, length: Double)] = []
        defer { parts.forEach { try? fm.removeItem(at: $0.url) } }
        for (i, l) in lines.enumerated() {
            guard let r = speechRequest(l.text, voice: voice, key: key) else { throw Problem("That voice ID doesn't look right. Check it in Settings, under AI Narration.") }
            let (data, cost) = try await costed(r, from: who)
            // As each line comes back, so stopping halfway still counts what was spoken.
            await used(cost ?? l.text.count)
            let kind = data.starts(with: Data("RIFF".utf8)) ? "wav" : data.starts(with: Data("caff".utf8)) ? "caf" : "mp3"
            let u = folder.appendingPathComponent("line-\(i)-\(UUID().uuidString).\(kind)")
            try data.write(to: u)
            let long = try await AVURLAsset(url: u).load(.duration).seconds
            guard long > 0 else { throw Problem("\(who) sent back a sound that couldn't be played.") }
            parts.append((u, l.start, long))
            await progress(Double(i + 1) / Double(lines.count) * 0.9)
        }
        let spots = place(parts.map { ($0.start, $0.length) }, kept: kept, cuts: cuts)
        let comp = AVMutableComposition()
        guard let track = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CocoaError(.fileWriteUnknown) }
        var dropped = 0
        for (p, at) in zip(parts, spots) {
            guard let at else { dropped += 1; continue }
            let a = AVURLAsset(url: p.url)
            guard let t = try await a.loadTracks(withMediaType: .audio).first else { continue }
            let room = min(p.length, kept.upperBound - at)
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: room, preferredTimescale: 44100)), of: t, at: CMTime(seconds: at, preferredTimescale: 44100))
        }
        guard dropped < parts.count else { throw Problem("None of the lines fit in the video.") }
        let out = folder.appendingPathComponent("narration-\(UUID().uuidString).m4a")
        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetAppleM4A) else { throw CocoaError(.fileWriteUnknown) }
        session.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: duration, preferredTimescale: 44100))
        try await session.export(to: out, as: .m4a)
        await progress(1)
        return (out, dropped)
    }

    /// A copy of the recording with the narration, and any music and effects, each as one more sound of its own. The picture and the other sounds are copied as they are.
    static func add(_ added: [URL], to recording: AVAsset, as out: URL) async throws {
        let comp = AVMutableComposition(), length = try await recording.load(.duration)
        let all = CMTimeRange(start: .zero, duration: length)
        for t in try await recording.loadTracks(withMediaType: .video) + recording.loadTracks(withMediaType: .audio) {
            guard let to = comp.addMutableTrack(withMediaType: t.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CocoaError(.fileWriteUnknown) }
            if t.mediaType == .video { to.preferredTransform = try await t.load(.preferredTransform) }
            try to.insertTimeRange(CMTimeRange(start: .zero, duration: min(length, try await t.load(.timeRange).duration)), of: t, at: .zero)
        }
        for sound in added {
            let a = AVURLAsset(url: sound)
            guard let t = try await a.loadTracks(withMediaType: .audio).first, let to = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CocoaError(.fileReadCorruptFile) }
            try to.insertTimeRange(CMTimeRange(start: .zero, duration: min(length, try await a.load(.duration))), of: t, at: .zero)
        }
        _ = all
        try? FileManager.default.removeItem(at: out)
        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else { throw CocoaError(.fileWriteUnknown) }
        try await session.export(to: out, as: out.pathExtension.lowercased() == "mov" ? .mov : .mp4)
    }
    /// The name of a recording with narration added. The last sound in such a file is the narration.
    static let suffix = "-narrated"
}
