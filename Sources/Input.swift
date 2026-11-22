import AppKit
import CoreGraphics

// MARK: - Global input: middle mouse, trigger modifier, global shortcut, typing while open

final class InputMonitor {
    static let shared = InputMonitor()
    private let engine = Engine.shared
    private let prefs = Prefs.shared
    private(set) var tap: CFMachPort?

    private var swallowedKeys = Set<Int64>()
    private var swallowLeftUp = false
    private var swallowRightUp = false
    private var middleHeld = false

    private var modDown = false
    private var modDownAt = Date()
    private var modInterrupted = false
    private var holdOpened = false
    private var lastTapAt = Date.distantPast

    @discardableResult
    func start() -> Bool {
        if tap != nil { return true }
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                    .otherMouseDown, .otherMouseUp, .otherMouseDragged, .mouseMoved, .leftMouseDragged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: { _, type, event, refcon in
            let me = Unmanaged<InputMonitor>.fromOpaque(refcon!).takeUnretainedValue()
            return me.handle(type, event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        self.tap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        if prefs.isRecording { return pass }

        switch type {
        case .otherMouseDown:
            guard prefs.middleMouse, event.getIntegerValueField(.mouseEventButtonNumber) == 2 else { return pass }
            middleHeld = true
            engine.open(.mouseHold)      // open() closes instead if already open
            return nil
        case .otherMouseUp:
            guard middleHeld, event.getIntegerValueField(.mouseEventButtonNumber) == 2 else { return pass }
            middleHeld = false
            engine.triggerReleased()
            return nil
        case .otherMouseDragged:
            if middleHeld { engine.mouseMoved(); return nil }
            return pass
        case .mouseMoved, .leftMouseDragged:
            if engine.isOpen { engine.mouseMoved() }
            return pass
        case .leftMouseDown:
            if modDown { modInterrupted = true }
            if engine.isOpen, engine.click() { swallowLeftUp = true; return nil }
            return pass
        case .leftMouseUp:
            if swallowLeftUp { swallowLeftUp = false; return nil }
            return pass
        case .rightMouseDown:
            if engine.isOpen { engine.close(); swallowRightUp = true; return nil }
            return pass
        case .rightMouseUp:
            if swallowRightUp { swallowRightUp = false; return nil }
            return pass
        case .flagsChanged:
            handleModifier(event)
            return pass
        case .keyDown:
            return handleKeyDown(event) ? nil : pass
        case .keyUp:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            return swallowedKeys.remove(code) != nil ? nil : pass
        default:
            return pass
        }
    }

    private func handleModifier(_ event: CGEvent) {
        let key = prefs.triggerKey
        guard key != .none else { return }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        let relevant = key == .hyper || code == key.keyCode
        if !relevant { if modDown { modInterrupted = true }; return }
        let down = key.isDown(event.flags)

        if down && !modDown {
            modDown = true
            modDownAt = Date()
            modInterrupted = false
            if prefs.triggerStyle == .hold {
                if engine.isOpen { engine.close(); holdOpened = false }
                else { engine.open(.keyHold); holdOpened = true }
            }
        } else if !down && modDown {
            modDown = false
            let quick = Date().timeIntervalSince(modDownAt) < 0.35 && !modInterrupted
            switch prefs.triggerStyle {
            case .hold:
                if holdOpened { holdOpened = false; engine.triggerReleased() }
            case .tap:
                if quick { engine.toggle(.press) }
            case .doubleTap:
                if quick {
                    if Date().timeIntervalSince(lastTapAt) < 0.4 { lastTapAt = .distantPast; engine.toggle(.press) }
                    else { lastTapAt = Date() }
                }
            }
        }
    }

    /// Returns true when the key is consumed.
    private func handleKeyDown(_ event: CGEvent) -> Bool {
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        if let sc = prefs.shortcut, sc.matches(code: code, flags: flags) {
            if !isRepeat { engine.toggle(.press) }
            swallowedKeys.insert(code)
            return true
        }
        if modDown { modInterrupted = true }
        guard engine.isOpen else { return false }
        swallowedKeys.insert(code)

        switch code {
        case 53: engine.close()                                   // esc
        case 36, 76: engine.commitSelected()                      // return / enter
        case 51: engine.backspace()                               // delete
        case 123: engine.move(dx: -1, dy: 0)
        case 124: engine.move(dx: 1, dy: 0)
        case 125: engine.move(dx: 0, dy: 1)
        case 126: engine.move(dx: 0, dy: -1)
        case 48: engine.move(dx: flags.contains(.maskShift) ? -1 : 1, dy: 0)  // tab
        default:
            if !isRepeat, let ch = Keyboard.character(for: CGKeyCode(code)) { engine.type(ch) }
        }
        return true
    }
}

// MARK: - Trackpad gesture (multi-finger tap) via the system multitouch framework

typealias MTContactCallback = @convention(c) (Int32, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32

private let mtCallback: MTContactCallback = { _, _, fingers, timestamp, _ in
    let n = Int(fingers)
    DispatchQueue.main.async { GestureMonitor.shared.frame(fingers: n, time: timestamp) }
    return 0
}

final class GestureMonitor {
    static let shared = GestureMonitor()
    private var started = false
    private var devices: CFArray?
    private var touching = false
    private var startTime = 0.0
    private var maxFingers = 0
    private var aborted = false

    func startIfNeeded() {
        guard !started, Prefs.shared.gesture != .off else { return }
        guard let h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW),
              let pList = dlsym(h, "MTDeviceCreateList"),
              let pRegister = dlsym(h, "MTRegisterContactFrameCallback"),
              let pStart = dlsym(h, "MTDeviceStart") else { return }
        typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
        typealias Register = @convention(c) (UnsafeMutableRawPointer, MTContactCallback) -> Void
        typealias Start = @convention(c) (UnsafeMutableRawPointer, Int32) -> Void
        let createList = unsafeBitCast(pList, to: CreateList.self)
        let register = unsafeBitCast(pRegister, to: Register.self)
        let startDevice = unsafeBitCast(pStart, to: Start.self)
        guard let list = createList()?.takeRetainedValue() else { return }
        devices = list
        for i in 0..<CFArrayGetCount(list) {
            guard let raw = CFArrayGetValueAtIndex(list, i) else { continue }
            let dev = UnsafeMutableRawPointer(mutating: raw)
            register(dev, mtCallback)
            startDevice(dev, 0)
        }
        started = true
    }

    func frame(fingers: Int, time: Double) {
        let target = Prefs.shared.gesture.rawValue
        guard target > 0 else { return }
        if fingers > 0 && !touching {
            touching = true; startTime = time; maxFingers = fingers; aborted = false
        }
        guard touching else { return }
        maxFingers = max(maxFingers, fingers)
        if time - startTime > 0.3 { aborted = true }
        if fingers == 0 {
            touching = false
            if !aborted && maxFingers == target { Engine.shared.toggle(.press) }
        }
    }
}
