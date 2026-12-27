#if !STORE || CHECKS
import AVFoundation
import AppKit
import SwiftUI

/// AI narration, checked without sending anything: a stand-in answers in place of the two services.
extension SelfTest {
    /// A second or so of a plain tone, as a sound file's bytes.
    private static func tone(_ seconds: Double) -> Data {
        let rate = 22050, n = Int(seconds * Double(rate))
        var d = Data()
        func put32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func put16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(Data("RIFF".utf8)); put32(UInt32(36 + n * 2)); d.append(Data("WAVEfmt ".utf8)); put32(16); put16(1); put16(1); put32(UInt32(rate)); put32(UInt32(rate * 2)); put16(2); put16(16)
        d.append(Data("data".utf8)); put32(UInt32(n * 2))
        for i in 0..<n { put16(UInt16(bitPattern: Int16(sin(Double(i) * 2 * .pi * 440 / Double(rate)) * 9000))) }
        return d
    }

    static func narrationChecks(_ output: URL, _ movie: URL) {
        let d = Prefs.defaults, keys = ["aiTermsAgreed", "aiNarration", "aiProvider", "aiModel", "aiModel-anthropic", "aiModel-google", "aiModel-openai", "aiAddress", "aiVoice", "aiVoiceFavorites", "aiLastIntent", "aiUsage", "aiMusic", "aiEffects", "aiVoice-elevenlabs", "aiVoice-grok"], old = keys.map { ($0, d.object(forKey: $0)) }
        let realSend = Narrator.send, realService = Secrets.service, realSamples = Narrator.samples
        Narrator.samples = output.appendingPathComponent("voice-samples"); try? FileManager.default.removeItem(at: Narrator.samples)
        Secrets.service = "com.mikekool.koolshot.ai.check"
        defer { NarrationPrefs.Provider.allCases.forEach { Secrets.set("", for: .script($0)) }; Secrets.set("", for: .voice); Secrets.set("", for: .grokVoice); Secrets.service = realService; Narrator.samples = realSamples; Narrator.send = realSend; for (k, v) in old { d.set(v, forKey: k) }; Usage.shared.reload(); VoiceFavorites.shared.reload() }
        keys.forEach { d.removeObject(forKey: $0) }
        Usage.shared.reload(); VoiceFavorites.shared.reload()
        NarrationPrefs.Provider.allCases.forEach { Secrets.set("", for: .script($0)) }; Secrets.set("", for: .voice); Secrets.set("", for: .grokVoice)
        d.set("deepseek", forKey: "aiProvider")

        // Off until the terms are agreed to and it's switched on.
        NarrationPrefs.on = true
        check(!NarrationPrefs.on && !NarrationPrefs.agreed && !NarrationPrefs.ready, "AI narration can't be turned on before the terms are agreed to")
        NarrationPrefs.agreed = true
        let agreedOnly = NarrationPrefs.on
        NarrationPrefs.on = true
        check(!agreedOnly && NarrationPrefs.on && !NarrationPrefs.ready, "agreeing doesn't turn it on; the switch does, and it still needs keys and a voice")
        NarrationPrefs.agreed = false
        check(!NarrationPrefs.on && !d.bool(forKey: "aiNarration"), "taking back the agreement turns it off")
        check(NarrationPrefs.terms.contains("optional") && NarrationPrefs.terms.contains("ElevenLabs") && NarrationPrefs.terms.contains("xAI") && NarrationPrefs.terms.contains("Keychain") && NarrationFeature.included, "the terms say what is sent, to whom, and where the keys are kept")
        NarrationPrefs.agreed = true; NarrationPrefs.on = true

        // Keys live in the Keychain, not in settings.
        let stored = Secrets.set("  check-script-key-123  ", for: .script(.deepseek)) && Secrets.set("check-voice-key-456", for: .voice)
        check(stored && Secrets.get(.script(.deepseek)) == "check-script-key-123" && Secrets.has(.voice), "keys are kept in the Keychain")
        check(!d.dictionaryRepresentation().values.contains { ($0 as? String)?.contains("check-script-key") == true || ($0 as? String)?.contains("check-voice-key") == true }, "and never in koolShot's settings")
        d.set("voiceABC123", forKey: "aiVoice")
        check(NarrationPrefs.ready && NarrationPrefs.model == "deepseek-v4-pro" && NarrationPrefs.address == "https://api.deepseek.com", "with both keys and a voice it's ready")
        // Each service has its own key and its own model, and is spoken to in its own way.
        d.set("anthropic", forKey: "aiProvider")
        check(NarrationPrefs.firstWriter == .deepseek && NarrationPrefs.writers == [.deepseek] && !Secrets.has(.script(.anthropic)) && NarrationPrefs.model == "claude-opus-5-6", "a key saved for one service is never used for another")
        d.set("claude-sonnet-5-6", forKey: "aiModel-anthropic")
        let was = NarrationPrefs.model; d.set("deepseek", forKey: "aiProvider")
        check(was == "claude-sonnet-5-6" && NarrationPrefs.model == "deepseek-v4-pro", "each service remembers its own model")
        let cu = Narrator.endpoint("https://api.anthropic.com/v1", .anthropic), cr = cu.map { Narrator.scriptRequest(to: $0, .anthropic, key: "CK", model: "claude-opus-5-6", intent: "Explain it", notes: "", length: 20, json: true) }
        let cb = (cr?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any]
        check(cu?.absoluteString == "https://api.anthropic.com/v1/messages" && cr?.value(forHTTPHeaderField: "x-api-key") == "CK" && cr?.value(forHTTPHeaderField: "Authorization") == nil && cr?.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21"
              && cb?["model"] as? String == "claude-opus-5-6" && (cb?["max_tokens"] as? Int ?? 0) >= 4000 && (cb?["system"] as? String)?.contains("voiceover") == true && cb?["temperature"] == nil
              && ((cb?["messages"] as? [[String: String]])?.first?["content"])?.contains("Explain it") == true, "Claude is asked the way Anthropic's API expects")
        let gu = Narrator.endpoint("https://generativelanguage.googleapis.com/v1beta", .gemini, model: "gemini-pro-latest"), gr = gu.map { Narrator.scriptRequest(to: $0, .gemini, key: "GK", model: "gemini-pro-latest", intent: "Explain it", notes: "", length: 20, json: true) }
        let gb = (gr?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any]
        check(gu?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models/gemini-pro-latest:generateContent" && gr?.value(forHTTPHeaderField: "x-goog-api-key") == "GK" && gu?.query == nil
              && gb?["contents"] != nil && gb?["systemInstruction"] != nil && Narrator.endpoint("https://generativelanguage.googleapis.com/v1beta", .gemini, model: "x/../y?key=1") == nil, "Gemini is asked the way Google's API expects, with the key kept out of the address")
        let script = "{\"lines\":[{\"start\":1,\"text\":\"Hello there.\"}]}"
        func said(_ o: Any, _ k: NarrationPrefs.Provider.Kind) -> String? { (try? JSONSerialization.data(withJSONObject: o)).flatMap { try? Narrator.content(of: $0, k, from: "X") } }
        check(said(["content": [["type": "thinking", "thinking": ""], ["type": "text", "text": script]], "stop_reason": "end_turn"], .anthropic) == script
              && said(["candidates": [["content": ["parts": [["text": "hm", "thought": true], ["text": script]]]]]], .gemini) == script
              && said(["choices": [["message": ["content": script]]]], .chat) == script
              && said(["content": [], "stop_reason": "refusal"], .anthropic) == nil && said(["promptFeedback": ["blockReason": "SAFETY"]], .gemini) == nil, "each service's answer is read, and a refusal is not taken for a script")

        check(Narrator.endpoint("https://api.deepseek.com")?.absoluteString == "https://api.deepseek.com/chat/completions" && Narrator.endpoint("https://x.example/v1/chat/completions")?.absoluteString == "https://x.example/v1/chat/completions"
              && Narrator.endpoint("http://api.deepseek.com") == nil && Narrator.endpoint("nonsense") == nil, "only a secure address is ever used")
        let rq = Narrator.scriptRequest(to: Narrator.endpoint("https://api.deepseek.com")!, key: "K", model: "deepseek-v4-pro", intent: "Show new hires how to file an expense", notes: "[0:02] on screen: Expenses", length: 30, json: true)
        let body = (rq.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any], msgs = body?["messages"] as? [[String: String]]
        check(rq.httpMethod == "POST" && rq.value(forHTTPHeaderField: "Authorization") == "Bearer K" && body?["model"] as? String == "deepseek-v4-pro" && (body?["response_format"] as? [String: String])?["type"] == "json_object"
              && msgs?.last?["content"]?.contains("file an expense") == true && msgs?.last?["content"]?.contains("[0:02] on screen: Expenses") == true && msgs?.first?["content"]?.contains("30 seconds") == true,
              "the script request carries the intent, what's on screen, and the length")
        let got = try? Narrator.lines(from: "Here you go:\n```json\n{\"lines\":[{\"start\":8,\"text\":\"Then press Submit.\"},{\"start\":0,\"text\":\"This is the expenses page, where every claim starts.\"},{\"start\":1,\"text\":\"Pick a date first.\"},{\"start\":40,\"text\":\"Too late.\"},{\"start\":9,\"text\":\"  \"}]}\n```", length: 30)
        check(got?.map(\.text) == ["This is the expenses page, where every claim starts.", "Pick a date first.", "Then press Submit."] && got?[0].start == 0 && (got?[1].start ?? 0) >= 3.5 && got?[2].start == 8,
              "a script is put in order, each line given time to be said, and nothing kept past the end")
        check((try? Narrator.lines(from: "Sorry, I can't.", length: 30)) == nil && (try? Narrator.lines(from: "{\"lines\":[]}", length: 30)) == nil, "an answer that isn't a script is refused")

        var arrow = Annotation(tool: .arrow, points: [.zero, CGPoint(x: 9, y: 9)], color: .red, level: 1); arrow.span = 6...8
        var word = Annotation(tool: .text, points: [.zero], color: .red, level: 1); word.text = "Click here"; word.span = 2.5...3.5
        var gone = Annotation(tool: .rect, points: [.zero, CGPoint(x: 9, y: 9)], color: .red, level: 1); gone.span = 4.2...4.8
        let notes = Narrator.notes(readings: [(0, "Expenses\nNew claim"), (2, "Expenses\nNew claim\nAmount"), (4, "ok")], marks: [arrow, word, gone], kept: 0...10, cuts: [4...5])
        check(notes == "[0:00] on screen: Expenses | New claim\n[0:02] on screen: Amount\n[0:02] the words “Click here” are written on screen\n[0:05] an arrow is drawn",
              "the recording is described by what's new on screen and what was drawn, at the saved video's times")
        check(Narrator.place([(0, 2), (1, 2), (3.5, 2), (8.9, 3)], kept: 0...10, cuts: [4...5]) == [0, 5, 7.15, nil], "spoken lines follow one another, never cross a cut, and one that can't fit is left out")
        check(Narrator.speechRequest("Hi", voice: "../evil", key: "K") == nil && Narrator.speechRequest("Hi", voice: "abcDEF123", key: "K")?.url?.absoluteString == "https://api.elevenlabs.io/v1/text-to-speech/abcDEF123?output_format=mp3_44100_128"
              && Narrator.speechRequest("Hi", voice: "abcDEF123", key: "K")?.value(forHTTPHeaderField: "xi-api-key") == "K", "a voice request goes only to ElevenLabs, with a plain voice ID")

        // The whole way through, with a stand-in for both services.
        var asked: [String] = [], refuse = false, noMusic = false
        Narrator.send = { r in
            let host = r.url?.host ?? "", path = r.url?.path ?? ""
            // Looking at the balance or the voices is free, and happens whenever the sheet is showing.
            if !path.hasSuffix("/user/subscription"), !path.hasSuffix("/voices") { asked.append(host + path) }
            if refuse { return (Data("{\"error\":\"bad key\"}".utf8), 401, nil) }
            if path.hasSuffix("/chat/completions") {
                let content = "{\"lines\":[{\"start\":0.2,\"text\":\"Here is the order summary.\"},{\"start\":2.2,\"text\":\"And the total.\"}]}"
                return (try JSONSerialization.data(withJSONObject: ["choices": [["message": ["role": "assistant", "content": content]]], "usage": ["prompt_tokens": 900, "completion_tokens": 340]]), 200, nil)
            }
            if host == "api.grok.com" {
                if path.hasSuffix("/voices") { return (Data("{\"voices\":[{\"voice_id\":\"eve\",\"name\":\"Eve\",\"language\":\"en\"},{\"voice_id\":\"rex\",\"name\":\"Rex\"}]}".utf8), 200, nil) }
                return (tone(0.8), 200, nil)
            }
            if path.hasSuffix("/messages") { return (Data("{\"content\":[{\"type\":\"text\",\"text\":\"{\\\"lines\\\":[{\\\"start\\\":0.2,\\\"text\\\":\\\"Orders, at a glance.\\\"}]}\"}],\"usage\":{\"input_tokens\":100,\"output_tokens\":50}}".utf8), 200, nil) }
            if path.hasSuffix("/voices") { return (Data("{\"voices\":[{\"voice_id\":\"v2\",\"name\":\"Zed\",\"preview_url\":\"http://plain.example/zed.mp3\"},{\"voice_id\":\"v1\",\"name\":\"amy\",\"preview_url\":\"https://samples.example/amy.mp3\"}]}".utf8), 200, nil) }
            if path.hasSuffix("/music") { return noMusic ? (Data("{}".utf8), 402, nil) : (tone(3), 200, 300) }
            if path.hasSuffix("/sound-generation") { return (tone(0.6), 200, 40) }
            if path.hasSuffix("/user/subscription") { return (Data("{\"character_count\":1200,\"character_limit\":30000,\"next_character_count_reset_unix\":1798000000}".utf8), 200, nil) }
            return (tone(0.8), 200, 25)
        }
        let voices = waitFor(20, { try await Narrator.voices(key: "K") })
        check(voices?.map(\.name) == ["amy", "Zed"] && voices?.first?.id == "v1", "the voices on the account are listed by name")
        check(voices?.first?.sample?.absoluteString == "https://samples.example/amy.mp3" && voices?.last?.sample == nil, "each voice brings its free sample, and only from a secure address")
        // Favorites: starred voices come first, and are kept with their name and sample.
        do {
            let f = VoiceFavorites.shared, all = voices ?? []
            check(f.split(all).favorites.isEmpty && f.split(all).others.map(\.name) == ["amy", "Zed"], "with no favorites the voices are in one list")
            if let zed = all.last { f.add(zed); f.add(zed) }
            check(f.split(all).favorites.map(\.name) == ["Zed"] && f.split(all).others.map(\.name) == ["amy"], "a starred voice moves above the others, once")
            f.add(.init(id: "pasted9", name: "Boss")); if let amy = all.first { f.add(amy) }
            f.reload()
            check(f.list.map(\.name) == ["amy", "Boss", "Zed"] && f.split([]).favorites.count == 3 && f.find("v1", in: [])?.sample?.absoluteString == "https://samples.example/amy.mp3", "favorites are remembered, with samples, before any list has loaded")
            f.refresh(from: [.init(id: "v2", name: "Abe")])
            check(f.list.map(\.name) == ["Abe", "amy", "Boss"], "a voice renamed at ElevenLabs is renamed here, and one that isn't in the list is kept")
            f.remove("v2"); f.remove("v1"); f.reload()
            check(f.list.map(\.id) == ["pasted9"] && f.split(all).others.count == 2, "taking the star off puts a voice back with the others")
            f.add(all[1])
            let v = NSHostingView(rootView: Form { VoicePicker(voice: .constant("v2"), voices: all); VoicePicker(voice: .constant("v1"), voices: all) }.formStyle(.grouped)); v.frame = CGRect(x: 0, y: 0, width: 420, height: 120)
            v.layoutSubtreeIfNeeded(); v.display(); snapshot(v, output.appendingPathComponent("narration-favorites.png"))
            f.remove("v2"); f.remove("pasted9")
        }
        // Connect: one tiny question in each service's own format, and a plain answer either way.
        let base = URL(string: "https://x.example/v1")!
        func sent(_ k: NarrationPrefs.Provider.Kind) -> (URLRequest, [String: Any]) {
            let r = Narrator.connectRequest(to: base, k, key: "KEY", model: "m1")
            return (r, (r.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:])
        }
        let (ca, cab) = sent(.anthropic), (cg, cgb) = sent(.gemini), (cc, ccb) = sent(.chat)
        check(ca.value(forHTTPHeaderField: "x-api-key") == "KEY" && cab["max_tokens"] as? Int == 64 && cab["model"] as? String == "m1" && cab["system"] == nil, "Connect asks Claude one short question")
        check(cg.value(forHTTPHeaderField: "x-goog-api-key") == "KEY" && cgb["contents"] != nil && cgb["generationConfig"] == nil, "Connect asks Gemini one short question")
        check(cc.value(forHTTPHeaderField: "Authorization") == "Bearer KEY" && (ccb["messages"] as? [[String: Any]])?.count == 1 && ccb["response_format"] == nil, "Connect asks a chat service one short question")
        let before = asked.count
        let fine: Bool? = waitFor(20, { try await Narrator.connect(url: Narrator.endpoint("https://x.example/v1")!, key: "K", model: "m1"); return true })
        check(fine == true && asked.count == before + 1, "Connect succeeds when the service answers, with one request")
        guard let (clip, frame) = waitFor(40, { try await Clip.load(movie, owned: false) }) else { check(false, "a recording loads"); return }
        let e = EditorWindowController(image: frame, scale: 2, screen: nil, clip: clip)
        defer { e.close() }
        let job = NarrationJob(asset: clip.asset, marks: [], kept: 0...clip.duration, cuts: [1...1.5], duration: clip.duration)
        job.intent = "Explain the order summary to a new customer"
        do { let h = NSHostingView(rootView: NarrationView(job: job)); h.frame = CGRect(x: 0, y: 0, width: 560, height: NarrationView.height); h.layoutSubtreeIfNeeded(); h.display(); snapshot(h, output.appendingPathComponent("narration-intent.png")) }
        job.write()
        let end = Date().addingTimeInterval(90)
        while job.busy, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        check(job.phase == .script && job.lines.map(\.text) == ["Here is the order summary.", "And the total."] && asked.last == "api.deepseek.com/chat/completions" && job.characters == 40, "Write Script reads the recording and comes back with a script to check")
        check(job.tokens == Tokens(read: 900, written: 340) && Usage.shared.month().scripts["deepseek"] == job.tokens && job.usedText.contains("DeepSeek") && job.credits == 0, "the tokens the script used are counted and shown")
        func count(_ o: Any, _ k: NarrationPrefs.Provider.Kind) -> Tokens? { (try? JSONSerialization.data(withJSONObject: o)).flatMap { Tokens(in: $0, k) } }
        check(count(["usage": ["input_tokens": 100, "cache_read_input_tokens": 20, "output_tokens": 50]], .anthropic) == Tokens(read: 120, written: 50)
              && count(["usageMetadata": ["promptTokenCount": 80, "candidatesTokenCount": 30, "thoughtsTokenCount": 40]], .gemini) == Tokens(read: 80, written: 70)
              && count(["choices": []], .chat) == nil, "each service's own token count is read, and none is made up when it doesn't say")
        let host = NSHostingView(rootView: NarrationView(job: job)); host.frame = CGRect(x: 0, y: 0, width: 560, height: NarrationView.height)
        host.layoutSubtreeIfNeeded(); host.display(); snapshot(host, output.appendingPathComponent("narration-script.png"))
        check(Dictation.joined("", " for new customers ") == "for new customers" && Dictation.joined("Explain the build", "for new customers") == "Explain the build for new customers" && Dictation.joined("Explain it\n", "slowly") == "Explain it\nslowly" && Dictation.joined("Kept", "  ") == "Kept",
              "what's dictated is added after what was typed")
        check(Dictation.blocked(nil) != nil && (Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") as? String)?.contains("on this Mac") != false, "dictation only runs when the Mac can do it by itself, and says so")
        var sound: URL?, dropped = -1
        job.onDone = { sound = $0.first?.1; dropped = $1 }
        job.speak()
        while job.phase == .speaking, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        let first = job.made?.file
        check(job.phase == .heard && sound == nil && first.map { FileManager.default.fileExists(atPath: $0.path) } == true && job.voice == "voiceABC123", "Make Voice stops to let the narration be heard before it's kept, in the voice from Settings")
        check(job.credits == 50 && Usage.shared.month().credits == 50, "ElevenLabs' own charge is counted, not a guess from the length")
        check(waitFor(20, { try await Narrator.balance(key: "K") })?.left == 28800, "what's left on the ElevenLabs account is read")
        job.balance = waitFor(20, { try await Narrator.balance(key: "K") })
        host.layoutSubtreeIfNeeded(); host.display(); snapshot(host, output.appendingPathComponent("narration-heard.png"))
        job.phase = .script; job.voice = "voiceXYZ789"; job.speak()
        while job.phase == .speaking, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        check(job.phase == .heard && asked.suffix(2).allSatisfy { $0 == "api.elevenlabs.io/v1/text-to-speech/voiceXYZ789" } && first.map { FileManager.default.fileExists(atPath: $0.path) } == true && job.takes.count == 2 && job.made?.file != first
              && Prefs.defaults.string(forKey: "aiVoice") == "voiceABC123", "another voice can be chosen and the narration made again; the earlier take is kept to compare, and Settings keeps its voice")
        job.phase = .script; job.voice = "voiceABC123"; job.speak()
        while job.phase == .speaking, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        let later = Calendar.current.date(byAdding: .month, value: 1, to: Date())!
        check(job.credits == 150 && Usage.shared.month().credits == 150 && Usage.shared.month(later).credits == 0, "every try is counted, and a new month starts from nothing")
        let unused = job.takes.dropLast().map(\.file)
        job.use()
        check(unused.count == 2 && unused.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) } && sound.map { FileManager.default.fileExists(atPath: $0.path) } == true, "using one take throws away the others")
        let long = sound.flatMap { u in waitFor(20, { try await AVURLAsset(url: u).load(.duration).seconds }) } ?? 0
        print("      narration: \(asked.count) requests, phase \(job.phase), sound \(String(format: "%.2f", long)) s, dropped \(dropped)")
        check(sound != nil && dropped == 0 && abs(long - clip.duration) < 0.3 && asked.suffix(2).allSatisfy { $0 == "api.elevenlabs.io/v1/text-to-speech/voiceABC123" }, "Make Voice has each line spoken and lays them out along the recording")
        if let sound {
            let out = output.appendingPathComponent("made-up-both\(Narrator.suffix).mp4")
            let before = waitFor(20, { try await clip.asset.loadTracks(withMediaType: .audio).count }) ?? -1
            let ok = waitFor(120, { try await Narrator.add([sound], to: clip.asset, as: out); return true }) ?? false
            let made = ok ? waitFor(40, { try await Clip.load(out, owned: false) }) : nil
            check(ok && made?.clip.sounds.count == before + 1 && made?.clip.sounds.last?.name == "Narration" && abs((made?.clip.duration ?? 0) - clip.duration) < 0.1, "the narration becomes one more sound of the recording, with its own row")
            made?.clip.close()
            try? FileManager.default.removeItem(at: sound)
        }
        check(SoundTrack.names(URL(fileURLWithPath: "/x/a-both-narrated.mp4"), [2, 1, 1]) == ["Computer", "Microphone", "Narration"] && SoundTrack.names(URL(fileURLWithPath: "/x/a-narrated.mp4"), [1]) == ["Narration"], "the other sounds keep their names")
        providerChecks(output, clip, asked: { asked })
        backingChecks(output, clip, asked: { asked }, answers: { noMusic = $0 })
        refuse = true
        let counted = Usage.shared.month().credits
        let turned: String? = waitFor(20, { do { try await Narrator.connect(url: Narrator.endpoint("https://x.example/v1")!, from: "DeepSeek", key: "check-script-key-123", model: "m1"); return "connected" } catch { return error.localizedDescription } })
        check(turned?.contains("DeepSeek didn't accept the key") == true && turned?.contains("check-script-key") == false, "Connect says so when the key is refused, without showing the key")
        job.phase = .intent; job.write()
        while job.busy, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        if case .failed(let why) = job.phase { check(why.contains("didn't accept the key") && !why.contains("check-script-key"), "a refused key is explained, without showing the key") } else { check(false, "a refused key is explained") }
        let shut: String? = waitFor(20, { do { _ = try await Narrator.balance(key: "check-voice-key-456"); return "seen" } catch { return error.localizedDescription } })
        check(shut?.contains("isn't allowed to see your balance") == true && Usage.shared.month().credits == counted, "a key that can't see the balance is explained, and refused requests aren't counted")
        NarrationPrefs.on = false
        let n = asked.count
        job.phase = .intent; job.write(); job.speak()
        check(asked.count == n && !job.busy, "switched off, nothing is sent")

        // The Settings tab, off and on.
        NarrationPrefs.agreed = false
        for (name, on) in [("narration-settings-off.png", false), ("narration-settings-on.png", true)] {
            if on { NarrationPrefs.agreed = true; NarrationPrefs.on = true }
            let v = NSHostingView(rootView: SettingsWindow.page(AnyView(NarrationSettings()), 640)); v.frame = CGRect(x: 0, y: 0, width: 520, height: 640)
            let w = NSWindow(contentRect: v.frame, styleMask: [.titled], backing: .buffered, defer: false); w.contentView = v
            v.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.3)); v.display(); snapshot(v, output.appendingPathComponent(name))
        }
        do {
            let v = NSHostingView(rootView: SettingsWindow.page(AnyView(Form { UsageSection(hasVoice: true) }), 300)); v.frame = CGRect(x: 0, y: 0, width: 520, height: 300)
            v.layoutSubtreeIfNeeded(); v.display(); snapshot(v, output.appendingPathComponent("narration-usage.png"))
        }
        // A pop-up from macOS must never be left underneath koolShot's own floating windows.
        func win(_ owner: String, _ w: Double, _ h: Double) -> [String: Any] { [kCGWindowOwnerName as String: owner, kCGWindowAlpha as String: 1.0, kCGWindowBounds as String: ["X": 0, "Y": 0, "Width": w, "Height": h]] }
        check(SystemPrompt.showing([win("Finder", 800, 600), win("UserNotificationCenter", 260, 300)]) && SystemPrompt.showing([win("SecurityAgent", 420, 240)])
              && !SystemPrompt.showing([win("Finder", 800, 600), win("UserNotificationCenter", 30, 24), win("Safari", 260, 300)]), "a permission pop-up from macOS is recognised, and ordinary windows are not")
        var popUp = false
        SystemPrompt.fake = { popUp }
        defer { SystemPrompt.fake = nil }
        func pause(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        let rec = Recorder()
        if let screen = NSScreen.main {
            rec.prepare(CGRect(x: 100, y: 100, width: 640, height: 360), on: screen)
            pause(0.2)
            let shown = rec.border?.isVisible == true && rec.pill?.isVisible == true
            popUp = true; pause(0.8)
            let hidden = rec.steppedAside && rec.border?.isVisible == false && rec.pill?.isVisible == false
            popUp = false; pause(0.8)
            check(shown && hidden && !rec.steppedAside && rec.border?.isVisible == true && rec.pill?.isVisible == true, "the recording outline and controls make way for a pop-up, and come back when it's answered")
            Recorder.onAsking(true); pause(0.1)
            let asked = rec.steppedAside && rec.pill?.isVisible == false
            Recorder.onAsking(false); pause(0.1)
            check(asked && rec.pill?.isVisible == true, "they also make way the moment koolShot itself asks for the microphone or camera")
            rec.cancel(); pause(0.1)
            popUp = true; pause(0.6)
            check(rec.border == nil && !rec.steppedAside, "and nothing comes back after the recording is cancelled")
            popUp = false
        }
        let cap = CaptureController()
        cap.fakeScreens = { [] }
        cap.selectArea(recording: true)
        pause(0.2)
        let up = !cap.overlays.isEmpty && cap.overlays.allSatisfy { $0.isVisible }
        popUp = true; pause(0.8)
        let away = cap.steppedAside && cap.overlays.allSatisfy { !$0.isVisible }
        popUp = false; pause(0.8)
        check(up && away && !cap.steppedAside && cap.overlays.allSatisfy { $0.isVisible }, "the selection screen makes way for a pop-up too, keeping the selection going")
        cap.overlays.first?.overlay.cancelOperation(nil); pause(0.1)
        check(Store.page(id: "1234567890")?.absoluteString == "https://apps.apple.com/app/id1234567890" && Store.page(id: "") == nil && Store.page(id: "12/x") == nil, "the store edition shares its page in the store")
        if Store.edition {
            check(Updates.home == Store.page && !Prefs.showKeys && !TapOverlay.mayWatchKeys, "the store edition shares only its store page, and never watches keys")
        } else {
        Updates.copyLink()
        check(NSPasteboard.general.string(forType: .string) == "https://koolshot.app" && Updates.shareItems.count == 2, "Copy Link to koolShot puts the site's address on the clipboard")
        }
        check(SettingsWindow.tabs.last?.title == "AI Narration" && !SettingsWindow.tabs.contains { $0.title == "AI Control" }, "AI narration has a Settings tab of its own, after the others, and nothing offers to let an AI drive koolShot")
    }

    /// Several services with keys at once: switching between them, and comparing what they make.
    private static func providerChecks(_ output: URL, _ clip: Clip, asked: () -> [String]) {
        let d = Prefs.defaults, end = Date().addingTimeInterval(90)
        func settle(_ job: NarrationJob) { while job.busy || job.makingSample, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) } }
        func there(_ u: URL) -> Bool { FileManager.default.fileExists(atPath: u.path) }
        let gr = Narrator.speechRequest("Hello", voice: "grok:eve", key: "GK"), gb = (gr?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any]
        check(gr?.url?.absoluteString == "https://api.grok.com/v1/tts" && gr?.value(forHTTPHeaderField: "Authorization") == "Bearer GK" && gr?.value(forHTTPHeaderField: "xi-api-key") == nil && gb?["voice_id"] as? String == "eve" && gb?["text"] as? String == "Hello" && gb?["language"] as? String == "auto"
              && Narrator.speechRequest("x", voice: "grok:a/b", key: "K") == nil && Narrator.speechRequest("x", voice: "grok:", key: "K") == nil, "Grok is asked to speak the way its API expects")
        check(VoiceService.of("abc123") == .elevenlabs && VoiceService.of("grok:eve") == .grok && VoiceService.plain("grok:eve") == "eve", "a voice says which service it's from, and older settings are still ElevenLabs'")
        check(!VoiceService.usable.contains(.grok), "without a Grok key its voices aren't offered")
        d.set("grok:eve", forKey: "aiVoice")
        check(NarrationPrefs.firstVoice != "grok:eve", "a voice whose service has no key isn't begun with")
        _ = Secrets.set("check-grok-key", for: .grokVoice); _ = Secrets.set("check-claude-key", for: .script(.anthropic))
        check(Secrets.get(.voice) == "check-voice-key-456" && Secrets.get(.grokVoice) == "check-grok-key" && NarrationPrefs.writers == [.anthropic, .deepseek] && VoiceService.usable == [.elevenlabs, .grok] && NarrationPrefs.firstVoice == "grok:eve", "every key is kept at once")
        check(waitFor(20, { try await Narrator.voices(.grok, key: "K") })?.map(\.id) == ["grok:eve", "grok:rex"], "Grok's voices are listed")
        d.set("voiceABC123", forKey: "aiVoice"); d.set("deepseek", forKey: "aiProvider")

        let real = Narrator.send
        nonisolated(unsafe) var auth: [String: String] = [:]
        Narrator.send = { r in auth[r.url?.host ?? ""] = (r.allHTTPHeaderFields ?? [:]).filter { ["authorization", "x-api-key", "xi-api-key"].contains($0.key.lowercased()) }.map(\.value).joined(); return try await real(r) }
        defer { Narrator.send = real }
        let job = NarrationJob(asset: clip.asset, marks: [], kept: 0...clip.duration, cuts: [], duration: clip.duration)
        job.intent = "Explain it"
        check(job.services == [.anthropic, .deepseek] && job.service == .deepseek && job.model == "deepseek-v4-pro", "the Narrate window offers each script service with a key, beginning with the one in Settings")
        job.write(); settle(job)
        job.lines[0].text = "My own words."
        job.phase = .intent; job.service = .anthropic
        let models = job.models; job.model = "claude-haiku-5-5"
        let h = NSHostingView(rootView: NarrationView(job: job)); h.frame = CGRect(x: 0, y: 0, width: 560, height: NarrationView.height)
        func picture(_ name: String) { h.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.2)); h.layoutSubtreeIfNeeded(); h.display(); snapshot(h, output.appendingPathComponent(name)) }
        picture("narration-service.png")
        job.write(); settle(job)
        check(models.contains("claude-opus-5-6") && asked().last == "api.anthropic.com/v1/messages" && job.lines.map(\.text) == ["Orders, at a glance."] && job.drafts.count == 2 && job.drafts[1].title.contains("claude-haiku-5-5") && d.string(forKey: "aiProvider") == "deepseek", "another service and model can write the script, without changing Settings")
        let two = job.draft
        job.show(draft: job.drafts[0].id)
        check(job.lines.first?.text == "My own words." && job.lines.count == 2, "the first script is still there, with the changes made to it")
        job.speak(); settle(job)
        let a = job.made
        job.phase = .script; job.show(draft: two); job.voice = "grok:rex"
        let spent = job.credits, wasSpoken = Usage.shared.month().characters ?? 0
        job.speak(); settle(job)
        let b = job.made
        check(asked().last == "api.grok.com/v1/tts" && job.credits == spent && job.spoken == 20 && (Usage.shared.month().characters ?? 0) - wasSpoken == 20 && job.usedText.contains("Grok 20 characters") && job.usedText.contains("DeepSeek") && job.usedText.contains("Anthropic"), "Grok speaks it, and what each service used is counted apart")
        check(auth["api.grok.com"] == "Bearer check-grok-key" && auth["api.anthropic.com"] == "check-claude-key" && auth["api.deepseek.com"] == "Bearer check-script-key-123" && auth["api.elevenlabs.io"] == "check-voice-key-456", "each key goes only to its own company")
        check(job.takes.count == 2 && a?.file != b?.file && a.map { there($0.file) } == true && b.map { there($0.file) } == true && b?.title == "Rex (Grok), script 2 by Anthropic", "both takes are kept to compare")
        picture("narration-compare.png")
        if let a { job.show(take: a.id) }
        check(job.made?.id == a?.id && job.voice == "voiceABC123" && job.lines.first?.text == "My own words.", "choosing a take goes back to its script and voice")
        job.phase = .script; job.loadVoices()
        while job.voices.isEmpty, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        check(Set(job.voices.map(\.service)) == [.elevenlabs, .grok], "voices from both services are in one list")
        picture("narration-scripts.png")
        job.voice = "grok:eve"; let n = asked().count
        job.playSample(); settle(job); let once = asked().count; let madeOne = job.sample.map(there) == true
        job.play(nil); job.playSample(); settle(job); job.play(nil)
        check(once == n + 1 && asked().count == once && madeOne, "a Grok sample is made once and kept")
        var kept: [URL] = []
        job.onDone = { s, _ in kept = s.map(\.1) }
        if let a { job.show(take: a.id) }
        job.use()
        check(kept == [a?.file].compactMap { $0 } && kept.allSatisfy(there) && b.map { !there($0.file) } == true, "the take that's used is kept, and the other thrown away")
        kept.forEach { try? FileManager.default.removeItem(at: $0) }
        // Only Grok: enough for a narration, without music from ElevenLabs.
        _ = Secrets.set("", for: .voice); d.removeObject(forKey: "aiVoice")
        check(NarrationPrefs.ready && NarrationPrefs.firstVoice.hasPrefix("grok:"), "a Grok key alone is enough to have a script spoken")
        let solo = NarrationJob(asset: clip.asset, marks: [], kept: 0...clip.duration, cuts: [], duration: clip.duration)
        solo.lines = [.init(start: 0.2, text: "Hello.")]; solo.wantsMusic = true; solo.style = "calm piano"; solo.speak(); settle(solo)
        check(solo.phase == .heard && solo.sounds.map(\.0) == [.narration] && solo.backingNote.contains("no ElevenLabs key"), "without an ElevenLabs key the music is left out, and it says why")
        solo.wantsMusic = false; solo.discard()
        _ = Secrets.set("check-voice-key-456", for: .voice); _ = Secrets.set("", for: .grokVoice); _ = Secrets.set("", for: .script(.anthropic)); d.set("voiceABC123", forKey: "aiVoice")
    }

    /// Music and sound effects under a narration, with the same stand-in answering.
    private static func backingChecks(_ output: URL, _ clip: Clip, asked: () -> [String], answers: (Bool) -> Void) {
        let end = Date().addingTimeInterval(90)
        func settle(_ job: NarrationJob) { while job.busy, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) } }
        let mr = Narrator.musicRequest("calm piano", seconds: 1, key: "K"), er = Narrator.effectRequest(.init(start: 1, text: "soft click", seconds: 1), key: "K")
        func body(_ r: URLRequest) -> [String: Any] { (r.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:] }
        check(mr.url?.absoluteString.hasPrefix("https://api.elevenlabs.io/v1/music?") == true && body(mr)["music_length_ms"] as? Int == 3000 && body(mr)["force_instrumental"] as? Bool == true && body(mr)["model_id"] as? String == "music_v2_5"
              && er.url?.path == "/v1/sound-generation" && body(er)["text"] as? String == "soft click" && body(er)["duration_seconds"] as? Double == 1 && er.value(forHTTPHeaderField: "xi-api-key") == "K", "music and effects are asked for the way ElevenLabs expects, with no singing over the voice")
        let x = Narrator.extras(from: "{\"lines\":[],\"music\":\" soft piano \",\"effects\":[{\"start\":9,\"text\":\"late\"},{\"start\":2,\"text\":\"click\",\"seconds\":99},{\"start\":1},{\"start\":0.5,\"text\":\"whoosh\"}]}", length: 5)
        check(x.music == "soft piano" && x.effects.map(\.text) == ["whoosh", "click"] && x.effects.last?.seconds == 5 && Narrator.extras(from: "no", length: 5).effects.isEmpty, "suggested music and effects are read, and odd ones left out")
        check(Narrator.extraPrompt(music: false, effects: false).isEmpty && Narrator.extraPrompt(music: true, effects: false).contains("music") && !Narrator.extraPrompt(music: true, effects: false).contains("\"effects\""), "the script service is only asked for what was ticked")

        let job = NarrationJob(asset: clip.asset, marks: [], kept: 0...clip.duration, cuts: [1...1.5], duration: clip.duration)
        check(!job.wantsMusic && !job.wantsEffects, "music and effects are off until they're chosen")
        job.lines = [.init(start: 0.2, text: "Here is the total.")]; job.phase = .script
        var n = asked().count
        job.speak(); settle(job)
        check(job.sounds.map(\.0) == [.narration] && asked().count == n + 1, "without them only the voice is made")
        job.phase = .script; job.wantsMusic = true; job.wantsEffects = true
        job.effects = [.init(start: 0.3, text: "soft click", seconds: 0.5), .init(start: 1.4, text: "", seconds: 1)]
        check(job.asksMusic && job.asksEffects && job.effectCredits == 20, "what the effects will cost is worked out first, and an empty one isn't counted")
        let h = NSHostingView(rootView: NarrationView(job: job)); h.frame = CGRect(x: 0, y: 0, width: 560, height: NarrationView.height)
        h.layoutSubtreeIfNeeded(); h.display(); snapshot(h, output.appendingPathComponent("narration-backing.png"))
        n = asked().count; let spent = job.credits
        job.speak(); settle(job)
        let long = job.sounds.compactMap { s in waitFor(20, { try await AVURLAsset(url: s.1).load(.duration).seconds }) }
        check(job.phase == .heard && job.sounds.map(\.0) == [.narration, .music, .effects] && long.count == 3 && long.allSatisfy { $0 > 0.3 && $0 < clip.duration + 0.3 } && abs(long[1] - clip.duration) < 0.3 && asked().count == n + 3 && job.credits - spent == 365, "voice, music and effects are three separate sounds, the music as long as the recording, and each one is counted")
        h.layoutSubtreeIfNeeded(); h.display(); snapshot(h, output.appendingPathComponent("narration-backing-heard.png"))
        n = asked().count
        job.phase = .script; job.speak(); settle(job)
        check(asked().count == n + 1 && job.sounds.count == 3, "trying another voice doesn't pay for the music and effects again")
        job.phase = .script; job.style = "something else"; answers(true); job.speak(); settle(job); answers(false)
        check(job.phase == .heard && job.sounds.map(\.0) == [.narration, .effects] && job.backingNote.contains("doesn't allow music"), "a key or plan that can't make music is explained, and the rest is kept")
        // The person's own music: used as it is, with nothing sent.
        let own = output.appendingPathComponent("own-music.wav"); try? tone(0.9).write(to: own)
        n = asked().count
        job.phase = .script; job.ownMusic = own; check(!job.asksMusic, "a file of one's own isn't charged for")
        job.speak(); settle(job)
        check(job.sounds.count == 3 && asked().count == n + 1, "a music file can be used instead, and it isn't sent anywhere")
        let peaks = job.sounds.first { $0.0 == .music }.flatMap { m in waitFor(30, { () -> [Float] in
            let a = AVURLAsset(url: m.1); guard let t = try await a.loadTracks(withMediaType: .audio).first else { return [] }
            let s = SoundTrack(name: "m", track: t); await s.measure(a); return s.peaks }) } ?? []
        func loud(_ t: Double) -> Bool { peaks.indices.contains(Int(t * 100)) && peaks[Int(t * 100)] > 0.1 }
        check(loud(0.5) && !loud(1.25) && loud(clip.duration - 0.4), "music shorter than the video starts over, and leaves out the part that's cut")
        try? FileManager.default.removeItem(at: own)

        var kept: [(AddedSound, URL)] = []
        job.onDone = { s, _ in kept = s }
        job.use()
        check(kept.count == 3 && kept.allSatisfy { FileManager.default.fileExists(atPath: $0.1.path) }, "all three are handed on")
        let ending = kept.map(\.0.ending).joined(), out = output.appendingPathComponent("made-up-both\(ending).mp4")
        let before = waitFor(20, { try await clip.asset.loadTracks(withMediaType: .audio).count }) ?? -1
        let ok = waitFor(120, { try await Narrator.add(kept.map(\.1), to: clip.asset, as: out); return true }) ?? false
        let made = ok ? waitFor(40, { try await Clip.load(out, owned: false) }) : nil
        check(made?.clip.sounds.count == before + 3 && made?.clip.sounds.suffix(3).map(\.name) == ["Narration", "Music", "Sound effects"], "each is on a sound row of its own, by name")
        made?.clip.close()
        check(AddedSound.endings(of: "koolShot 5-both\(ending)") == "-both-narrated-withmusic-witheffects" && AddedSound.endings(of: "holiday") == ""
              && SoundTrack.names(URL(fileURLWithPath: "/x/recording-both\(ending).mp4"), [2, 1, 1, 2, 2]) == ["Computer", "Microphone", "Narration", "Music", "Sound effects"], "a saved project keeps the names of its sounds")
        check(AddedSound.music.edit.volume < 0.3 && AddedSound.music.edit.fadeOut && AddedSound.narration.edit == SoundEdit(), "music starts out quiet, under the voice")
        kept.forEach { try? FileManager.default.removeItem(at: $0.1) }
        BackingPrefs.music = false; BackingPrefs.effects = false
        do {
            let v = NSHostingView(rootView: SettingsWindow.page(AnyView(Form { BackingSettings() }), 380)); v.frame = CGRect(x: 0, y: 0, width: 520, height: 380)
            v.layoutSubtreeIfNeeded(); v.display(); snapshot(v, output.appendingPathComponent("narration-backing-settings.png"))
        }
    }
}
#endif
