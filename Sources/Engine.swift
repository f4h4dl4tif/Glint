import AppKit
import SwiftUI

enum OpenSource { case mouseHold, keyHold, press }

struct OverlayLayout: Equatable {
    var frames: [CGRect] = []
    var center: CGPoint = .zero      // fan: ring center · palette: label position
    var hubRadius: CGFloat = 0
    var discRadius: CGFloat = 0
    var card: CGRect = .zero         // palette / list background
    var cols: Int = 1
}

/// The switcher's state machine: opening at the pointer, typing, hovering, cycling, committing.
final class Engine: ObservableObject {
    static let shared = Engine()

    @Published var items: [AppEntry] = []
    @Published var selected: Int?
    @Published var query = ""
    @Published var shown = false
    @Published var layout = OverlayLayout()
    @Published var mode: UIMode = .fan
    @Published var iconSize: CGFloat = 62
    @Published var canvas: CGSize = .zero
    /// Glass theme is on and the system supports Liquid Glass.
    @Published var glass = false

    private(set) var isOpen = false
    private var source: OpenSource = .press
    private var openedAt = Date()
    private var userPicked = false
    private var pickedByMouse = false
    private var movedSinceOpen = false
    private var screenFrame: CGRect = .zero
    private var visible: CGRect = .zero
    private var cursor: CGPoint = .zero
    private var mouseStart: CGPoint = .zero
    private var hideToken = 0

    let catalog = Catalog.shared
    let prefs = Prefs.shared
    lazy var panel = OverlayPanel(engine: self)
    var onOpenManagement: (() -> Void)?

    // MARK: Animation helpers

    var factor: Double { prefs.speed.factor }
    func anim(_ response: Double = 0.32, damping: Double = 0.78, delay: Double = 0) -> Animation? {
        factor == 0 ? nil : .spring(response: response * factor, dampingFraction: damping).delay(delay * factor)
    }

    private var ringLimit: Int { mode == .fan ? 20 : (mode == .palette ? 24 : 12) }
    private var searchLimit: Int { mode == .list ? 10 : 12 }

    // MARK: Open / close

    func toggle(_ src: OpenSource) { isOpen ? close() : open(src) }

    func open(_ src: OpenSource) {
        if isOpen { close(); return }  // repeating the trigger closes the UI
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else { return }
        screenFrame = screen.frame
        let vf = screen.visibleFrame
        visible = CGRect(x: vf.minX - screenFrame.minX, y: screenFrame.maxY - vf.maxY, width: vf.width, height: vf.height)
        cursor = toView(mouse)
        mode = prefs.mode
        iconSize = prefs.size.icon
        glass = prefs.glassTheme && GlassSupport.available
        canvas = screenFrame.size
        query = ""
        selected = nil
        userPicked = false
        pickedByMouse = false
        movedSinceOpen = false
        items = catalog.wheelApps(limit: ringLimit)
        layout = computeLayout(count: items.count)
        isOpen = true
        source = src
        openedAt = Date()
        mouseStart = mouse
        hideToken += 1
        shown = false
        // The overlay uses white text, so glass is drawn in its dark variant to stay legible
        // over light content. nil keeps the original (inherited) appearance when glass is off.
        panel.appearance = glass ? NSAppearance(named: .darkAqua) : nil
        panel.setFrame(screenFrame, display: false)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        if factor == 0 { shown = true } else { DispatchQueue.main.async { self.shown = true } }
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        hideToken += 1
        let token = hideToken
        let dur = 0.14 * factor
        guard dur > 0 else { panel.orderOut(nil); shown = false; return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = dur
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, token == self.hideToken else { return }
            self.panel.orderOut(nil)
            self.shown = false
        })
    }

    func commit(_ i: Int) {
        guard isOpen, items.indices.contains(i) else { return }
        let e = items[i]
        close()
        catalog.activate(e)
    }

    func commitSelected() {
        if let s = selected { commit(s) } else if !query.isEmpty && !items.isEmpty { commit(0) }
    }

    /// Middle button / held modifier released.
    func triggerReleased() {
        guard isOpen, source != .press else { return }
        if userPicked, let s = selected { commit(s); return }
        if Date().timeIntervalSince(openedAt) < 0.4 {
            source = .press      // quick click/tap → stays open ("press mode")
        } else {
            close()
        }
    }

    // MARK: Typing

    func type(_ raw: String) {
        let c = raw.lowercased()
        guard let ch = c.first, ch.isLetter || ch.isNumber || (ch == " " && !query.isEmpty) else { return }

        // Custom key bind → instant switch.
        if query.isEmpty, let id = prefs.keyBinds.first(where: { $0.value == c })?.key,
           !prefs.hidden.contains(id), let e = catalog.entry(forID: id) {
            close()
            catalog.activate(e)
            return
        }
        // Tapping the same first letter again cycles through the matches.
        if query == c, items.count > 1 {
            selected = ((selected ?? 0) + 1) % items.count
            userPicked = true
            pickedByMouse = false
            return
        }
        let newQuery = query + c
        let results = catalog.search(newQuery, limit: searchLimit)
        guard !results.isEmpty else { NSSound.beep(); return }
        query = newQuery
        setItems(results)
        selected = 0
        userPicked = true
        pickedByMouse = false
        if results.count == 1 {
            // Only one possible app: jump straight to it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
                guard let self, self.isOpen, self.query == newQuery else { return }
                self.commit(0)
            }
        }
    }

    func backspace() {
        guard !query.isEmpty else { return }
        query.removeLast()
        if query.isEmpty {
            setItems(catalog.wheelApps(limit: ringLimit))
            selected = nil
            userPicked = false
        } else {
            setItems(catalog.search(query, limit: searchLimit))
            selected = 0
        }
    }

    private func setItems(_ new: [AppEntry]) {
        withAnimation(anim(0.3, damping: 0.82)) {
            items = new
            layout = computeLayout(count: new.count)
        }
    }

    // MARK: Arrow keys

    func move(dx: Int, dy: Int) {
        guard !items.isEmpty else { return }
        let n = items.count
        var i = selected ?? -1
        switch mode {
        case .fan, .list:
            let d = dx + dy
            i = selected == nil ? (d >= 0 ? 0 : n - 1) : (i + d + n) % n
        case .palette:
            if selected == nil { i = 0 }
            else if dx != 0 { i = (i + dx + n) % n }
            else { let j = i + dy * layout.cols; if j >= 0 && j < n { i = j } }
        }
        selected = i
        userPicked = true
        pickedByMouse = false
    }

    // MARK: Mouse

    func mouseMoved() {
        guard isOpen else { return }
        let m = NSEvent.mouseLocation
        if !movedSinceOpen {
            guard hypot(m.x - mouseStart.x, m.y - mouseStart.y) > 4 else { return }
            movedSinceOpen = true
        }
        let p = toView(m)
        if let i = layout.frames.firstIndex(where: { $0.insetBy(dx: -4, dy: -4).contains(p) }) { pick(i); return }
        guard mode == .fan, !layout.frames.isEmpty else { return }
        let c = layout.center
        let d = hypot(p.x - c.x, p.y - c.y)
        if d <= layout.hubRadius + 4 {
            if pickedByMouse { selected = nil; userPicked = false; pickedByMouse = false }
            return
        }
        // Outside the hub: aim — the icon nearest the pointer's direction wins.
        let best = layout.frames.indices.min { a, b in
            hypot(layout.frames[a].midX - p.x, layout.frames[a].midY - p.y) < hypot(layout.frames[b].midX - p.x, layout.frames[b].midY - p.y)
        }
        if let best { pick(best) }
    }

    private func pick(_ i: Int) {
        if selected != i { selected = i }
        userPicked = true
        pickedByMouse = true
    }

    /// Returns true if the click was consumed by the overlay.
    func click() -> Bool {
        guard isOpen else { return false }
        let p = toView(NSEvent.mouseLocation)
        if let i = layout.frames.firstIndex(where: { $0.contains(p) }) { commit(i); return true }
        if mode == .fan {
            let d = hypot(p.x - layout.center.x, p.y - layout.center.y)
            if d <= layout.hubRadius { close(); onOpenManagement?(); return true }
            if d <= layout.discRadius { return true }
        } else if layout.card.contains(p) {
            return true
        }
        close()
        return false
    }

    // MARK: Geometry

    private func toView(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - screenFrame.minX, y: screenFrame.maxY - p.y) }

    private func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { lo > hi ? (lo + hi) / 2 : min(max(v, lo), hi) }

    func computeLayout(count n: Int) -> OverlayLayout {
        var L = OverlayLayout()
        let s = iconSize
        let t = s * 1.25
        switch mode {
        case .fan:
            // Concentric rings around the pointer; a new ring starts when one is full, so icons never clump.
            let r0 = max(s * 1.6, 64)
            var rings: [(CGFloat, Int)] = []
            var rem = n, k = 0
            // Prefer one evenly spaced ring while it stays reasonably compact.
            let singleR = max(r0, CGFloat(n) * t * 1.06 / (2 * .pi))
            if n > 0 && singleR <= r0 + t * 0.9 { rings.append((singleR, n)); rem = 0 }
            while rem > 0 {
                let r = r0 + CGFloat(k) * t * 1.06
                let cap = max(1, Int(floor(2 * .pi * r / (t * 1.06))))
                let c = min(cap, rem)
                rings.append((r, c)); rem -= c; k += 1
            }
            let outer = (rings.last?.0 ?? r0) + t / 2
            L.discRadius = outer + 14
            L.hubRadius = s * 0.8
            let pad = L.discRadius + 10
            let cx = clamp(cursor.x, visible.minX + pad, visible.maxX - pad)
            let cy = clamp(cursor.y, visible.minY + pad, visible.maxY - pad)
            L.center = CGPoint(x: cx, y: cy)
            for (ri, (r, c)) in rings.enumerated() {
                let step = 2 * CGFloat.pi / CGFloat(c)
                let start = -CGFloat.pi / 2 + (ri % 2 == 1 ? step / 2 : 0)
                for j in 0..<c {
                    let a = start + step * CGFloat(j)
                    L.frames.append(CGRect(x: cx + r * cos(a) - t / 2, y: cy + r * sin(a) - t / 2, width: t, height: t))
                }
            }
        case .palette:
            let cols = max(1, min(6, Int(ceil(sqrt(Double(max(n, 1)))))))
            let rows = max(1, Int(ceil(Double(n) / Double(cols))))
            let cell = t + 6, pad: CGFloat = 16, label: CGFloat = 34
            let w = max(CGFloat(cols) * cell + pad * 2, 200), h = CGFloat(rows) * cell + pad * 2 + label
            let x = clamp(cursor.x - w / 2, visible.minX + 8, visible.maxX - w - 8)
            let y = clamp(cursor.y - h / 2, visible.minY + 8, visible.maxY - h - 8)
            L.card = CGRect(x: x, y: y, width: w, height: h)
            L.cols = cols
            let gridW = CGFloat(cols) * cell
            let gx = x + (w - gridW) / 2
            for i in 0..<n {
                let r = i / cols, c = i % cols
                L.frames.append(CGRect(x: gx + CGFloat(c) * cell + 3, y: y + pad + CGFloat(r) * cell + 3, width: t, height: t))
            }
            L.center = CGPoint(x: L.card.midX, y: L.card.maxY - pad - label / 2 + 8)
        case .list:
            let rowH = max(38, s * 0.62 + 14), header: CGFloat = 54, pad: CGFloat = 10
            let w = min(visible.width - 40, 380 + s * 1.5)
            let maxRows = max(1, Int((visible.height * 0.75 - header - pad * 2) / rowH))
            let rowsShown = min(n, maxRows)
            let h = header + CGFloat(max(rowsShown, 1)) * rowH + pad * 2
            let x = visible.midX - w / 2, y = visible.midY - h / 2 - visible.height * 0.05
            L.card = CGRect(x: x, y: y, width: w, height: h)
            for i in 0..<rowsShown {
                L.frames.append(CGRect(x: x + pad, y: y + header + pad + CGFloat(i) * rowH, width: w - pad * 2, height: rowH))
            }
            L.center = CGPoint(x: L.card.midX, y: y + header / 2 + 4)
        }
        return L
    }
}
