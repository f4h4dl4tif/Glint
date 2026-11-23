import AppKit
import CoreGraphics

// MARK: - Option types

enum UIMode: String, CaseIterable, Identifiable {
    case fan, palette, list
    var id: String { rawValue }
    var title: String { ["fan": "Fan", "palette": "Palette", "list": "List"][rawValue]! }
    var blurb: String {
        switch self {
        case .fan: return "Apps fan out in a ring around your pointer."
        case .palette: return "A compact grid that pops up at your pointer."
        case .list: return "A searchable list in the center of the screen."
        }
    }
}

enum UISize: Int, CaseIterable, Identifiable {
    case small, medium, big, veryBig, huge
    var id: Int { rawValue }
    var title: String { ["Small", "Medium", "Big", "Very Big", "Huge"][rawValue] }
    var icon: CGFloat { [40, 50, 62, 78, 96][rawValue] }
}

enum AnimSpeed: Int, CaseIterable, Identifiable {
    case normal, fast, reallyFast, instant
    var id: Int { rawValue }
    var title: String { ["Normal", "Fast", "Really Fast", "Instant"][rawValue] }
    var factor: Double { [1.0, 0.6, 0.35, 0][rawValue] }
}

enum TriggerKey: String, CaseIterable, Identifiable {
    case none, rightCommand, rightOption, rightControl, rightShift, fn, hyper
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "None"
        case .rightCommand: return "Right ⌘ Command"
        case .rightOption: return "Right ⌥ Option"
        case .rightControl: return "Right ⌃ Control"
        case .rightShift: return "Right ⇧ Shift"
        case .fn: return "fn / 🌐"
        case .hyper: return "Hyperkey (⌃⌥⇧⌘)"
        }
    }
    var keyCode: Int64? {
        switch self {
        case .rightCommand: return 54
        case .rightOption: return 61
        case .rightControl: return 62
        case .rightShift: return 60
        case .fn: return 63
        default: return nil
        }
    }
    /// Device-dependent bit identifying the *right-hand* key in CGEventFlags.
    func isDown(_ flags: CGEventFlags) -> Bool {
        let raw = flags.rawValue
        switch self {
        case .none: return false
        case .rightCommand: return raw & 0x10 != 0
        case .rightOption: return raw & 0x40 != 0
        case .rightControl: return raw & 0x2000 != 0
        case .rightShift: return raw & 0x4 != 0
        case .fn: return flags.contains(.maskSecondaryFn)
        case .hyper: return flags.contains([.maskCommand, .maskAlternate, .maskControl, .maskShift])
        }
    }
}

enum TriggerStyle: String, CaseIterable, Identifiable {
    case hold, tap, doubleTap
    var id: String { rawValue }
    var title: String { ["hold": "Hold & type", "tap": "Tap", "doubleTap": "Double tap"][rawValue]! }
}

enum GestureTrigger: Int, CaseIterable, Identifiable {
    case off = 0, threeFingerTap = 3, fourFingerTap = 4, fiveFingerTap = 5
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .off: return "Off"
        case .threeFingerTap: return "Three-finger tap"
        case .fourFingerTap: return "Four-finger tap"
        case .fiveFingerTap: return "Five-finger tap"
        }
    }
}

struct Shortcut: Codable, Equatable {
    var keyCode: Int64
    var mods: UInt64

    static let modMask: UInt64 = CGEventFlags.maskCommand.rawValue | CGEventFlags.maskAlternate.rawValue
        | CGEventFlags.maskControl.rawValue | CGEventFlags.maskShift.rawValue

    func matches(code: Int64, flags: CGEventFlags) -> Bool {
        code == keyCode && (flags.rawValue & Shortcut.modMask) == mods
    }

    var display: String {
        let f = CGEventFlags(rawValue: mods)
        var s = ""
        if f.contains(.maskControl) { s += "⌃" }
        if f.contains(.maskAlternate) { s += "⌥" }
        if f.contains(.maskShift) { s += "⇧" }
        if f.contains(.maskCommand) { s += "⌘" }
        let special: [Int64: String] = [49: "Space", 36: "↩", 48: "⇥", 53: "⎋", 51: "⌫", 123: "←", 124: "→", 125: "↓", 126: "↑", 50: "`"]
        s += special[keyCode] ?? (Keyboard.character(for: CGKeyCode(keyCode))?.uppercased() ?? "#\(keyCode)")
        return s
    }
}

// MARK: - Persistent preferences

final class Prefs: ObservableObject {
    static let shared = Prefs()
    private let d = UserDefaults.standard

    @Published var mode: UIMode { didSet { d.set(mode.rawValue, forKey: "mode") } }
    @Published var size: UISize { didSet { d.set(size.rawValue, forKey: "size") } }
    @Published var speed: AnimSpeed { didSet { d.set(speed.rawValue, forKey: "speed") } }

    @Published var middleMouse: Bool { didSet { d.set(middleMouse, forKey: "middleMouse") } }
    @Published var triggerKey: TriggerKey { didSet { d.set(triggerKey.rawValue, forKey: "triggerKey") } }
    @Published var triggerStyle: TriggerStyle { didSet { d.set(triggerStyle.rawValue, forKey: "triggerStyle") } }
    @Published var shortcut: Shortcut? {
        didSet { d.set(shortcut.flatMap { try? JSONEncoder().encode($0) }, forKey: "shortcut") }
    }
    @Published var gesture: GestureTrigger { didSet { d.set(gesture.rawValue, forKey: "gesture") } }
    /// Liquid Glass look for the switcher overlay (macOS 26+). Off by default.
    @Published var glassTheme: Bool { didSet { d.set(glassTheme, forKey: "glassTheme") } }

    /// App management
    @Published var pinned: [String] { didSet { d.set(pinned, forKey: "pinned") } }
    @Published var hidden: Set<String> { didSet { d.set(Array(hidden), forKey: "hidden") } }
    @Published var keyBinds: [String: String] { didSet { d.set(keyBinds, forKey: "keyBinds") } }

    /// Learned usage: id -> [score, lastUsedEpoch]
    var usage: [String: [Double]] { didSet { d.set(usage, forKey: "usage") } }

    /// True while the shortcut recorder is capturing keys (the event tap stays out of the way).
    var isRecording = false

    private init() {
        mode = UIMode(rawValue: d.string(forKey: "mode") ?? "") ?? .fan
        size = UISize(rawValue: d.object(forKey: "size") as? Int ?? 2) ?? .big
        speed = AnimSpeed(rawValue: d.object(forKey: "speed") as? Int ?? 0) ?? .normal
        middleMouse = d.object(forKey: "middleMouse") as? Bool ?? true
        triggerKey = TriggerKey(rawValue: d.string(forKey: "triggerKey") ?? "") ?? .rightCommand
        triggerStyle = TriggerStyle(rawValue: d.string(forKey: "triggerStyle") ?? "") ?? .hold
        shortcut = (d.data(forKey: "shortcut")).flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) }
        gesture = GestureTrigger(rawValue: d.integer(forKey: "gesture")) ?? .off
        glassTheme = d.object(forKey: "glassTheme") as? Bool ?? false
        pinned = d.stringArray(forKey: "pinned") ?? []
        hidden = Set(d.stringArray(forKey: "hidden") ?? [])
        keyBinds = d.dictionary(forKey: "keyBinds") as? [String: String] ?? [:]
        usage = d.dictionary(forKey: "usage") as? [String: [Double]] ?? [:]
    }

    func bindKey(_ key: String, to id: String) {
        let k = String(key.lowercased().prefix(1))
        var binds = keyBinds
        if k.isEmpty || !k.first!.isLetter && !k.first!.isNumber {
            binds.removeValue(forKey: id)
        } else {
            for (other, v) in binds where v == k && other != id { binds.removeValue(forKey: other) }
            binds[id] = k
        }
        keyBinds = binds
    }

    func togglePin(_ id: String) {
        if let i = pinned.firstIndex(of: id) { pinned.remove(at: i) } else { pinned.append(id); hidden.remove(id) }
    }

    func toggleHidden(_ id: String) {
        if hidden.contains(id) { hidden.remove(id) } else { hidden.insert(id); pinned.removeAll { $0 == id } }
    }
}
