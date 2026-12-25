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
        let d = Prefs.defaults, keys = ["aiTermsAgreed", "aiNarration", "aiProvider", "aiModel", "aiModel-anthropic", "aiModel-google", "aiModel-openai", "aiAddress", "aiVoice", "aiLastIntent"], old = keys.map { ($0, d.object(forKey: $0)) }
        let realSend = Narrator.send, realService = Secrets.service
        Secrets.service = "com.mikekool.koolshot.ai.check"
        defer { NarrationPrefs.Provider.allCases.forEach { Secrets.set("", for: .script($0)) }; Secrets.set("", for: .voice); Secrets.service = realService; Narrator.send = realSend; for (k, v) in old { d.set(v, forKey: k) } }
        keys.forEach { d.removeObject(forKey: $0) }
        NarrationPrefs.Provider.allCases.forEach { Secrets.set("", for: .script($0)) }; Secrets.set("", for: .voice)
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
        check(NarrationPrefs.terms.contains("optional") && NarrationPrefs.terms.contains("ElevenLabs") && NarrationPrefs.terms.contains("Keychain") && NarrationFeature.included, "the terms say what is sent, to whom, and where the keys are kept")
        NarrationPrefs.agreed = true; NarrationPrefs.on = true

        // Keys live in the Keychain, not in settings.
        let stored = Secrets.set("  check-script-key-123  ", for: .script(.deepseek)) && Secrets.set("check-voice-key-456", for: .voice)
        check(stored && Secrets.get(.script(.deepseek)) == "check-script-key-123" && Secrets.has(.voice), "keys are kept in the Keychain")
        check(!d.dictionaryRepresentation().values.contains { ($0 as? String)?.contains("check-script-key") == true || ($0 as? String)?.contains("check-voice-key") == true }, "and never in koolShot's settings")
        d.set("voiceABC123", forKey: "aiVoice")
        check(NarrationPrefs.ready && NarrationPrefs.model == "deepseek-v4-pro" && NarrationPrefs.address == "https://api.deepseek.com", "with both keys and a voice it's ready")
        // Each service has its own key and its own model, and is spoken to in its own way.
        d.set("anthropic", forKey: "aiProvider")
        check(!NarrationPrefs.ready && !Secrets.has(.script(.anthropic)) && NarrationPrefs.model == "claude-opus-5-6", "a key saved for one service is never used for another")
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
        var asked: [String] = [], refuse = false
        Narrator.send = { r in
            let host = r.url?.host ?? "", path = r.url?.path ?? ""
            asked.append(host + path)
            if refuse { return (Data("{\"error\":\"bad key\"}".utf8), 401) }
            if path.hasSuffix("/chat/completions") {
                let content = "{\"lines\":[{\"start\":0.2,\"text\":\"Here is the order summary.\"},{\"start\":2.2,\"text\":\"And the total.\"}]}"
                return (try JSONSerialization.data(withJSONObject: ["choices": [["message": ["role": "assistant", "content": content]]]]), 200)
            }
            if path.hasSuffix("/voices") { return (Data("{\"voices\":[{\"voice_id\":\"v2\",\"name\":\"Zed\",\"preview_url\":\"http://plain.example/zed.mp3\"},{\"voice_id\":\"v1\",\"name\":\"amy\",\"preview_url\":\"https://samples.example/amy.mp3\"}]}".utf8), 200) }
            return (tone(0.8), 200)
        }
        let voices = waitFor(20, { try await Narrator.voices(key: "K") })
        check(voices?.map(\.name) == ["amy", "Zed"] && voices?.first?.id == "v1", "the voices on the account are listed by name")
        check(voices?.first?.sample?.absoluteString == "https://samples.example/amy.mp3" && voices?.last?.sample == nil, "each voice brings its free sample, and only from a secure address")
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
        do { let h = NSHostingView(rootView: NarrationView(job: job)); h.frame = CGRect(x: 0, y: 0, width: 560, height: 420); h.layoutSubtreeIfNeeded(); h.display(); snapshot(h, output.appendingPathComponent("narration-intent.png")) }
        job.write()
        let end = Date().addingTimeInterval(90)
        while job.busy, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        check(job.phase == .script && job.lines.map(\.text) == ["Here is the order summary.", "And the total."] && asked.last == "api.deepseek.com/chat/completions" && job.characters == 40, "Write Script reads the recording and comes back with a script to check")
        let host = NSHostingView(rootView: NarrationView(job: job)); host.frame = CGRect(x: 0, y: 0, width: 560, height: 420)
        host.layoutSubtreeIfNeeded(); host.display(); snapshot(host, output.appendingPathComponent("narration-script.png"))
        check(Dictation.joined("", " for new customers ") == "for new customers" && Dictation.joined("Explain the build", "for new customers") == "Explain the build for new customers" && Dictation.joined("Explain it\n", "slowly") == "Explain it\nslowly" && Dictation.joined("Kept", "  ") == "Kept",
              "what's dictated is added after what was typed")
        check(Dictation.blocked(nil) != nil && (Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") as? String)?.contains("on this Mac") != false, "dictation only runs when the Mac can do it by itself, and says so")
        var sound: URL?, dropped = -1
        job.onDone = { sound = $0; dropped = $1 }
        job.speak()
        while job.phase == .speaking, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        let first = job.made?.file
        check(job.phase == .heard && sound == nil && first.map { FileManager.default.fileExists(atPath: $0.path) } == true && job.voice == "voiceABC123", "Make Voice stops to let the narration be heard before it's kept, in the voice from Settings")
        host.layoutSubtreeIfNeeded(); host.display(); snapshot(host, output.appendingPathComponent("narration-heard.png"))
        job.phase = .script; job.voice = "voiceXYZ789"; job.speak()
        while job.phase == .speaking, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        check(job.phase == .heard && asked.suffix(2).allSatisfy { $0 == "api.elevenlabs.io/v1/text-to-speech/voiceXYZ789" } && first.map { !FileManager.default.fileExists(atPath: $0.path) } == true && job.made?.file != first
              && Prefs.defaults.string(forKey: "aiVoice") == "voiceABC123", "another voice can be chosen and the narration made again; the earlier try is thrown away and Settings keeps its voice")
        job.phase = .script; job.voice = "voiceABC123"; job.speak()
        while job.phase == .speaking, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        job.use()
        let long = sound.flatMap { u in waitFor(20, { try await AVURLAsset(url: u).load(.duration).seconds }) } ?? 0
        print("      narration: \(asked.count) requests, phase \(job.phase), sound \(String(format: "%.2f", long)) s, dropped \(dropped)")
        check(sound != nil && dropped == 0 && abs(long - clip.duration) < 0.3 && asked.suffix(2).allSatisfy { $0 == "api.elevenlabs.io/v1/text-to-speech/voiceABC123" }, "Make Voice has each line spoken and lays them out along the recording")
        if let sound {
            let out = output.appendingPathComponent("made-up-both\(Narrator.suffix).mp4")
            let before = waitFor(20, { try await clip.asset.loadTracks(withMediaType: .audio).count }) ?? -1
            let ok = waitFor(120, { try await Narrator.add(sound, to: clip.asset, as: out); return true }) ?? false
            let made = ok ? waitFor(40, { try await Clip.load(out, owned: false) }) : nil
            check(ok && made?.clip.sounds.count == before + 1 && made?.clip.sounds.last?.name == "Narration" && abs((made?.clip.duration ?? 0) - clip.duration) < 0.1, "the narration becomes one more sound of the recording, with its own row")
            made?.clip.close()
            try? FileManager.default.removeItem(at: sound)
        }
        check(SoundTrack.names(URL(fileURLWithPath: "/x/a-both-narrated.mp4"), [2, 1, 1]) == ["Computer", "Microphone", "Narration"] && SoundTrack.names(URL(fileURLWithPath: "/x/a-narrated.mp4"), [1]) == ["Narration"], "the other sounds keep their names")
        refuse = true
        let turned: String? = waitFor(20, { do { try await Narrator.connect(url: Narrator.endpoint("https://x.example/v1")!, from: "DeepSeek", key: "check-script-key-123", model: "m1"); return "connected" } catch { return error.localizedDescription } })
        check(turned?.contains("DeepSeek didn't accept the key") == true && turned?.contains("check-script-key") == false, "Connect says so when the key is refused, without showing the key")
        job.phase = .intent; job.write()
        while job.busy, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        if case .failed(let why) = job.phase { check(why.contains("didn't accept the key") && !why.contains("check-script-key"), "a refused key is explained, without showing the key") } else { check(false, "a refused key is explained") }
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
        Updates.copyLink()
        check(NSPasteboard.general.string(forType: .string) == "https://koolshot.app" && Updates.shareItems.count == 2, "Copy Link to koolShot puts the site's address on the clipboard")
        check(Array(SettingsWindow.tabs.map(\.title).suffix(2)) == ["AI Narration", "AI Control"], "AI narration and AI control each have a Settings tab of their own, after the others")
    }
}
