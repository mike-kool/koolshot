import AVFoundation
import Speech
import SwiftUI

/// Speaking instead of typing: the Mac turns what's said into text, on the Mac itself. Nothing said is sent anywhere.
@MainActor
final class Dictation: ObservableObject {
    @Published var listening = false
    @Published var note = ""
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?, task: SFSpeechRecognitionTask?
    private var run = 0

    /// What was there before, with what's been said added after it.
    nonisolated static func joined(_ before: String, _ said: String) -> String {
        let s = said.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return before }
        if before.isEmpty { return s }
        return before + (before.last?.isWhitespace == true ? "" : " ") + s
    }
    /// Why dictation can't start, or nil when it can. Only a recognizer that works on this Mac is used.
    nonisolated static func blocked(_ r: SFSpeechRecognizer?) -> String? {
        guard let r else { return "Dictation isn't available in this Mac's language." }
        if !r.supportsOnDeviceRecognition { return "This Mac can't turn speech into text by itself in this language, so dictation is off. Nothing you say is sent anywhere." }
        if !r.isAvailable { return "Dictation isn't available right now. Try again in a moment." }
        return nil
    }

    func toggle(_ text: Binding<String>) { if listening { stop() } else { start(text) } }

    func start(_ text: Binding<String>) {
        guard !listening else { return }
        note = ""; run += 1; let mine = run
        let recognizer = SFSpeechRecognizer()
        if let why = Self.blocked(recognizer) { note = why; return }
        SFSpeechRecognizer.requestAuthorization { speech in
            AVCaptureDevice.requestAccess(for: .audio) { mic in
                Task { @MainActor in
                    guard self.run == mine else { return }
                    guard speech == .authorized else { self.note = "Allow koolShot under Speech Recognition in System Settings, Privacy & Security, to dictate."; return }
                    guard mic else { self.note = "Allow koolShot to use the microphone in System Settings, Privacy & Security, to dictate."; return }
                    self.listen(recognizer!, text, mine)
                }
            }
        }
    }

    private func listen(_ recognizer: SFSpeechRecognizer, _ text: Binding<String>, _ mine: Int) {
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.shouldReportPartialResults = true; r.requiresOnDeviceRecognition = true; r.addsPunctuation = true
        let input = engine.inputNode, format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { note = "No microphone was found."; return }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in r.append(buffer) }
        do { engine.prepare(); try engine.start() } catch { input.removeTap(onBus: 0); note = "The microphone couldn't be started. " + error.localizedDescription; return }
        let before = text.wrappedValue
        request = r; listening = true
        task = recognizer.recognitionTask(with: r) { result, error in
            let said = result?.bestTranscription.formattedString, done = result?.isFinal == true || error != nil
            Task { @MainActor in
                guard self.run == mine else { return }
                if let said { text.wrappedValue = Self.joined(before, said) }
                if done { self.finish() }
            }
        }
    }

    func stop() { guard listening else { run += 1; return }; request?.endAudio(); finish() }
    private func finish() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        task?.finish(); task = nil; request = nil; listening = false; run += 1
    }
}

/// The microphone button beside a text box: click, talk, click again.
struct DictateButton: View {
    @ObservedObject var dictation: Dictation
    @Binding var text: String
    var body: some View {
        Button { dictation.toggle($text) } label: {
            Image(systemName: dictation.listening ? "stop.fill" : "mic.fill").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(dictation.listening ? Color.white : Color.primary).frame(width: 28, height: 28)
                .background(Circle().fill(dictation.listening ? Color.red : Color.primary.opacity(0.1)))
        }.buttonStyle(.plain)
        .help(dictation.listening ? "Stop listening" : "Say it instead of typing. Your Mac turns it into text itself; nothing you say is sent anywhere.")
        .accessibilityLabel(dictation.listening ? "Stop dictating" : "Dictate")
    }
}
