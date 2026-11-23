#if DEBUG
// Developer aid: `Glint --glass-snapshot <dir>` renders every overlay style with the
// Liquid Glass theme off and on, in light and dark, captures the real on-screen
// window (cacheDisplay can't render glass) and writes PNGs, then quits.
// Saved preferences are restored before quitting.

import AppKit
import SwiftUI

enum GlassSnapshot {
    typealias CapFn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    static func capture(_ window: NSWindow, crop: CGRect? = nil, below: Bool = false, to url: URL) {
        let f = unsafeBitCast(dlsym(dlopen(nil, RTLD_NOW), "CGWindowListCreateImage"), to: CapFn.self)
        // 1 = on screen only, 4 = below window, 8 = including window
        let opt: UInt32 = below ? (4 | 8) : (1 | 8)
        var rect = CGRect.null
        if let crop, let screen = window.screen {
            // crop is in the window's top-left view coordinates; convert to global CG (top-left) coords.
            let sf = screen.frame
            let primaryH = NSScreen.screens.first?.frame.height ?? sf.height
            let wf = window.frame
            rect = CGRect(x: wf.minX + crop.minX, y: primaryH - wf.maxY + crop.minY, width: crop.width, height: crop.height)
        }
        guard let img = f(rect, opt, UInt32(window.windowNumber), 1 | 8)?.takeRetainedValue(),
              let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) else {
            print("capture failed: \(url.lastPathComponent)"); return
        }
        try? png.write(to: url)
        print("wrote \(url.path)")
    }

    /// A full-screen window behind the overlay so the glass has real content to refract.
    static func makeBackdrop(dark: Bool, frame: CGRect) -> NSWindow {
        let w = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
        w.isOpaque = true
        w.contentView = NSHostingView(rootView: Backdrop(dark: dark))
        w.setFrame(frame, display: true)
        return w
    }

    struct Backdrop: View {
        let dark: Bool
        var body: some View {
            ZStack {
                (dark ? Color(white: 0.11) : Color(white: 0.96))
                // Mixed content everywhere: photo-like color blobs plus lines of text.
                GeometryReader { g in
                    ForEach(0..<24, id: \.self) { i in
                        Circle().fill([Color.blue, .orange, .green, .pink, .purple, .yellow][i % 6].opacity(dark ? 0.55 : 0.7))
                            .frame(width: 260, height: 260)
                            .position(x: CGFloat((i * 397) % Int(max(g.size.width, 1))), y: CGFloat((i * 241) % Int(max(g.size.height, 1))))
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(0..<60, id: \.self) { i in
                        Text(String(repeating: "The quick brown fox jumps over the lazy dog \(i). ", count: 6))
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(dark ? .white.opacity(0.85) : .black.opacity(0.85))
                            .lineLimit(1).fixedSize()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
            }
        }
    }

    static func run(dir: String) {
        let out = URL(fileURLWithPath: dir)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let d = UserDefaults.standard
        let savedMode = d.object(forKey: "mode")
        let savedGlass = d.object(forKey: "glassTheme")
        let p = Prefs.shared
        let e = Engine.shared
        let originalMode = p.mode, originalGlass = p.glassTheme

        var steps: [(String, () -> Void)] = []
        for dark in [false, true] {
            for mode in UIMode.allCases {
                for glass in [false, true] {
                    let name = "\(mode.rawValue)-\(glass ? "glass" : "plain")-\(dark ? "dark" : "light")"
                    steps.append((name, {
                        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                        p.mode = mode
                        p.glassTheme = glass
                    }))
                }
            }
        }

        var backdrop: NSWindow?
        func next(_ i: Int) {
            guard i < steps.count else { prefsShots(); return }
            let (name, setup) = steps[i]
            setup()
            let dark = name.hasSuffix("dark")
            backdrop?.orderOut(nil)
            let screen = NSScreen.main!
            backdrop = makeBackdrop(dark: dark, frame: screen.frame)
            backdrop?.orderFrontRegardless()
            if e.isOpen { e.close() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                e.open(.press)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    if let k = CommandLine.arguments.firstIndex(of: "--type"), CommandLine.arguments.indices.contains(k + 1) {
                        for ch in CommandLine.arguments[k + 1] { e.type(String(ch)) }
                    } else { e.selected = 1 }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        let L = e.layout
                        var r: CGRect
                        if e.mode == .fan {
                            r = CGRect(x: L.center.x - L.discRadius, y: L.center.y - L.discRadius, width: L.discRadius * 2, height: L.discRadius * 2)
                        } else { r = L.card }
                        r = r.insetBy(dx: -40, dy: -40)
                        capture(e.panel, crop: r, below: true, to: out.appendingPathComponent("\(name).png"))
                        e.close()
                        next(i + 1)
                    }
                }
            }
        }

        func prefsShots() {
            backdrop?.orderOut(nil)
            let shots: [(String, Bool, Bool)] = [("prefs-general-light", false, false), ("prefs-general-glass-light", false, true),
                                                 ("prefs-general-dark", true, false), ("prefs-general-glass-dark", true, true)]
            func step(_ i: Int) {
                guard i < shots.count else { finish(); return }
                let (name, dark, glass) = shots[i]
                NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                p.glassTheme = glass
                PrefsWindowController.shared.show(.general)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    if let w = NSApp.windows.first(where: { $0.title == "Glint" }) {
                        capture(w, to: out.appendingPathComponent("\(name).png"))
                    }
                    step(i + 1)
                }
            }
            step(0)
        }

        func finish() {
            p.mode = originalMode
            p.glassTheme = originalGlass
            if let savedMode { d.set(savedMode, forKey: "mode") } else { d.removeObject(forKey: "mode") }
            if let savedGlass { d.set(savedGlass, forKey: "glassTheme") } else { d.removeObject(forKey: "glassTheme") }
            d.synchronize()
            exit(0)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { next(0) }
    }
}
#endif
