#if !STORE || CHECKS
import AppKit
import AVFoundation

/// Edits each sound of a two-tone recording, saves it, and listens to the file.
extension SelfTest {
    private static func listen(_ url: URL) throws -> [Float] {
        let f = try AVAudioFile(forReading: url), b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
        try f.read(into: b)
        return Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
    }

    static func soundEditChecks(_ output: URL) {
        check(SoundTrack.names(URL(fileURLWithPath: "/x/1-both.mp4"), [2, 1]) == ["Computer", "Microphone"] && SoundTrack.names(URL(fileURLWithPath: "/x/1-both.mp4"), [1, 2]) == ["Microphone", "Computer"]
              && SoundTrack.names(URL(fileURLWithPath: "/x/1-microphone.mp4"), [2]) == ["Microphone"] && SoundTrack.names(URL(fileURLWithPath: "/x/holiday.mov"), [2]) == ["Sound"], "each sound gets the right name")

        if #available(macOS 27.0, *) { check(!Recorder.outputSettings().mixesAudioWithMicrophone, "macOS is told to keep the two sounds apart") }

        // 440 Hz throughout stands for the computer, 1000 Hz from 2 s for the microphone.
        let url = output.appendingPathComponent("recording-both.mov")
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.copyItem(at: output.appendingPathComponent("two-sounds.mov"), to: url)
        guard let (clip, first) = waitFor(40, { try await Clip.load(url, owned: false) }) else { check(false, "a recording with two sounds opens"); return }
        let e = EditorWindowController(image: first, scale: 2, screen: nil, clip: clip), m = e.model, tl = e.timeline!
        defer { e.window?.orderOut(nil); clip.close() }
        let end = Date().addingTimeInterval(10)
        while clip.sounds.contains(where: { $0.peaks.isEmpty }), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        check(clip.sounds.map(\.name) == ["Computer", "Microphone"] && tl.rows.count == 2, "the microphone and computer get a row each")
        let mic = clip.sounds[1].peaks
        check(mic.count > 380 && mic[100] < 0.02 && mic[300] > 0.2, "the shape of the sound is drawn where it happens")

        /// Saves and gives how strong each tone is from a to b, in seconds of the saved video.
        func save(_ name: String, _ level: Optimize?, _ spots: [(Double, Double)]) -> [(Double, Double)]? {
            let out = output.appendingPathComponent("sound-\(name).mp4")
            try? FileManager.default.removeItem(at: out)
            let plan = level.flatMap { e.plan($0, 25) }
            var ok: Bool?
            e.saveVideo(to: out, plan: plan) { ok = $0 }
            let end = Date().addingTimeInterval(30)
            while ok == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            guard ok == true, let s = try? listen(out) else { return nil }
            let r = spots.map { a, b -> (Double, Double) in
                let part = s[min(Int(a * 48000), s.count)..<min(Int(b * 48000), s.count)]
                return (strength(part, 440), strength(part, 1000))
            }
            print("      \(name): " + r.map { String(format: "%.2f/%.2f", $0.0, $0.1) }.joined(separator: "  "))
            return r
        }
        func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.03 }
        let late = [(2.5, 3.5)]

        tl.rows[0].toggleMute()
        check(!m.state.sounds[0].isHeard && m.state.sounds[1].isHeard && m.canUndo, "one sound can be muted")
        for l in [nil, Optimize.online] { check(save("computer-muted\(l == nil ? "" : "-online")", l, late).map { $0[0].0 < 0.01 && near($0[0].1, 0.3) } == true, "only the microphone is heard when the computer is muted") }
        m.undo(); tl.rows[1].toggleMute()
        check(save("mic-muted", nil, late).map { near($0[0].0, 0.3) && $0[0].1 < 0.01 } == true, "only the computer is heard when the microphone is muted")
        m.undo()
        check(save("both", nil, late).map { near($0[0].0, 0.3) && near($0[0].1, 0.3) } == true, "both are heard, and undo brings back a muted sound")

        tl.rows[0].volume.doubleValue = 0.5; tl.rows[0].slide()
        tl.rows[1].volume.doubleValue = 1.8; tl.rows[1].slide()
        for l in [nil, Optimize.online] { check(save("volumes\(l == nil ? "" : "-online")", l, late).map { near($0[0].0, 0.15) && near($0[0].1, 0.54) } == true, "each has its own volume, up or down") }
        m.undo(); m.undo()
        check(m.state.sounds == [SoundEdit(), SoundEdit()], "volume changes undo")

        // Trim just the microphone by dragging its ends, then trim the whole video too.
        e.window?.layoutIfNeeded()
        let y = tl.lane(1).midY
        func drag(_ a: Double, _ b: Double) {
            func ev(_ t: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
                NSEvent.mouseEvent(with: t, location: tl.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: 0, windowNumber: e.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            tl.mouseDown(with: ev(.leftMouseDown, tl.x(a))); tl.mouseDragged(with: ev(.leftMouseDragged, tl.x(b))); tl.mouseUp(with: ev(.leftMouseUp, tl.x(b)))
        }
        drag(4, 3); drag(0, 2.5)
        let s = m.state.sounds[1].span
        check(s.map { abs($0.lowerBound - 2.5) < 0.03 && abs($0.upperBound - 3) < 0.03 } == true && m.state.sounds[0].span == nil && !tl.isTrimmed, "dragging a sound's ends trims only that sound")
        m.checkpoint(); m.setTrim(1...3.5)
        check(save("mic-trimmed", nil, [(1.0, 1.4), (1.6, 1.9), (2.1, 2.4)]).map { $0.allSatisfy { near($0.0, 0.3) } && $0[0].1 < 0.02 && near($0[1].1, 0.3) && $0[2].1 < 0.02 } == true, "a trimmed sound stays in step with a trimmed video")
        m.undo()
        tl.rows[0].fadeIn(); tl.rows[0].fadeOut()
        check(save("fades", nil, [(0, 0.1), (0.45, 0.55), (1.5, 2), (3.9, 4)]).map { $0[0].0 < 0.05 && near($0[1].0, 0.15) && near($0[2].0, 0.3) && $0[3].0 < 0.05 } == true, "sound fades in and out")
        clip.seek(1.5); m.setSound(1) { $0.volume = 1.5 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        snapshot(e.window!.contentView!, output.appendingPathComponent("sound-rows.png"))

        for r in tl.rows { r.toggleMute() }
        check(!m.hasSound && e.plan(.small, 25)?.sound == 0, "with both muted, nothing is spent on sound")
        let silent = output.appendingPathComponent("sound-none.mp4")
        var ok: Bool?
        e.saveVideo(to: silent, plan: e.plan(.small, 25)) { ok = $0 }
        let stop = Date().addingTimeInterval(20)
        while ok == nil, Date() < stop { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        check(ok == true && waitFor { try await AVURLAsset(url: silent).loadTracks(withMediaType: .audio).isEmpty } == true, "both can be muted")
    }
}
#endif
