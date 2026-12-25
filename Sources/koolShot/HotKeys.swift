import AppKit
import Carbon.HIToolbox

struct HotKey: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32 // Carbon flags
    var label: String

    var display: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + label
    }

    /// Nil when the key has no modifier, since it would then be taken away from normal typing.
    init?(event: NSEvent) {
        let f = event.modifierFlags
        var m = 0
        if f.contains(.control) { m |= controlKey }
        if f.contains(.option) { m |= optionKey }
        if f.contains(.shift) { m |= shiftKey }
        if f.contains(.command) { m |= cmdKey }
        let functionKeys: [UInt16: String] = [122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9",
                                              109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15"]
        let special: [UInt16: String] = [49: "Space", 36: "↩", 48: "⇥", 123: "←", 124: "→", 125: "↓", 126: "↑"]
        let fn = functionKeys[event.keyCode]
        guard fn != nil || m & (controlKey | optionKey | cmdKey) != 0 else { return nil }
        let typed = event.characters(byApplyingModifiers: [])?.uppercased() ?? ""
        self.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(m), label: fn ?? special[event.keyCode] ?? (typed.isEmpty ? "?" : typed))
    }
    init(keyCode: UInt32, modifiers: UInt32, label: String) { self.keyCode = keyCode; self.modifiers = modifiers; self.label = label }
}

enum CaptureAction: UInt32, CaseIterable {
    case area = 1, screen = 2, record = 3, again = 4, scroll = 5
    /// In the order shown.
    static let allCases: [CaptureAction] = [.area, .again, .screen, .scroll, .record]
    var title: String { ["Capture area or window", "Capture whole screen", "Record screen", "Same area again", "Scrolling capture"][Int(rawValue) - 1] }
    var standard: HotKey {
        let (key, label) = [(kVK_ANSI_4, "4"), (kVK_ANSI_3, "3"), (kVK_ANSI_5, "5"), (kVK_ANSI_6, "6"), (kVK_ANSI_7, "7")][Int(rawValue) - 1]
        return HotKey(keyCode: UInt32(key), modifiers: UInt32(controlKey | shiftKey), label: label)
    }
}

@MainActor
final class HotKeyCenter: ObservableObject {
    static let shared = HotKeyCenter()
    @Published private(set) var keys: [CaptureAction: HotKey] = [:]
    @Published private(set) var failed: Set<CaptureAction> = []
    var onPress: (CaptureAction) -> Void = { _ in }
    private var refs: [EventHotKeyRef] = []

    private init() {
        for a in CaptureAction.allCases {
            keys[a] = Self.stored(a)
        }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let raw = id.id
            DispatchQueue.main.async { if let a = CaptureAction(rawValue: raw) { HotKeyCenter.shared.onPress(a) } }
            return noErr
        }, 1, &spec, nil, nil)
    }

    /// Nil when the user wants no hotkey for it.
    static func stored(_ a: CaptureAction) -> HotKey? {
        guard let data = Prefs.defaults.data(forKey: "hotkey-\(a.rawValue)") else { return a.standard }
        return data.isEmpty ? nil : (try? JSONDecoder().decode(HotKey.self, from: data)) ?? a.standard
    }
    static func store(_ key: HotKey?, for a: CaptureAction) {
        Prefs.defaults.set(key.flatMap { try? JSONEncoder().encode($0) } ?? Data(), forKey: "hotkey-\(a.rawValue)")
    }
    func set(_ key: HotKey?, for action: CaptureAction) {
        keys[action] = key
        Self.store(key, for: action)
        resume()
    }
    var isStandard: Bool { CaptureAction.allCases.allSatisfy { keys[$0] == $0.standard } }
    func restore() {
        for a in CaptureAction.allCases { keys[a] = a.standard; Prefs.defaults.removeObject(forKey: "hotkey-\(a.rawValue)") }
        resume()
    }
    func suspend() { refs.forEach { UnregisterEventHotKey($0) }; refs = [] }
    func resume() {
        suspend()
        failed = []
        for a in CaptureAction.allCases {
            guard let k = keys[a] else { continue }
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(k.keyCode, k.modifiers, EventHotKeyID(signature: 0x534E_4150, id: a.rawValue),
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { refs.append(ref) } else { failed.insert(a) }
        }
    }
}
