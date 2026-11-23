// Glint — a radial, type-to-switch app switcher and launcher for macOS.

import AppKit
import ApplicationServices
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    var retryTimer: Timer?
    var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Catalog.shared.startTracking()
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--glass-snapshot"), CommandLine.arguments.indices.contains(i + 1) {
            GlassSnapshot.run(dir: CommandLine.arguments[i + 1])
            return
        }
        #endif
        Engine.shared.onOpenManagement = { PrefsWindowController.shared.show(.apps) }
        setupStatusItem()

        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if !InputMonitor.shared.start() {
            retryTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] t in
                if InputMonitor.shared.start() { t.invalidate(); self?.rebuildMenu() }
            }
        }
        GestureMonitor.shared.startIfNeeded()
        Prefs.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildMenu() }
            .store(in: &cancellables)

        // Developer aid: `Glint --preview fan|palette|list` opens the overlay right away.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--preview") {
            let m = args.indices.contains(i + 1) ? UIMode(rawValue: args[i + 1]) : nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                if let m { Prefs.shared.mode = m }
                Engine.shared.open(.press)
                if let j = args.firstIndex(of: "--snapshot"), args.indices.contains(j + 1) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        if let k = args.firstIndex(of: "--type"), args.indices.contains(k + 1) {
                            for ch in args[k + 1] { Engine.shared.type(String(ch)) }
                        } else {
                            Engine.shared.selected = 1
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            guard let v = Engine.shared.panel.contentView,
                                  let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { exit(1) }
                            v.cacheDisplay(in: v.bounds, to: rep)
                            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[j + 1]))
                            exit(0)
                        }
                    }
                }
            }
            return
        }

        if !UserDefaults.standard.bool(forKey: "onboarded") {
            UserDefaults.standard.set(true, forKey: "onboarded")
            PrefsWindowController.shared.show(.general)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        PrefsWindowController.shared.show()
        return true
    }

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let img = NSImage(systemSymbolName: "circle.hexagongrid.fill", accessibilityDescription: "Glint")
        img?.isTemplate = true
        statusItem.button?.image = img
        rebuildMenu()
    }

    func rebuildMenu() {
        let p = Prefs.shared
        let menu = NSMenu()
        let ok = InputMonitor.shared.tap != nil
        let header = NSMenuItem(title: ok ? "Glint is ready" : "Waiting for Accessibility access…", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(item("Show Switcher", #selector(showSwitcher)))
        menu.addItem(.separator())
        let styleMenu = NSMenu()
        for m in UIMode.allCases {
            let it = item(m.title, #selector(setMode(_:)))
            it.representedObject = m.rawValue
            it.state = p.mode == m ? .on : .off
            styleMenu.addItem(it)
        }
        let style = NSMenuItem(title: "Style", action: nil, keyEquivalent: "")
        style.submenu = styleMenu
        menu.addItem(style)
        menu.addItem(item("Preferences…", #selector(openPrefs), key: ","))
        menu.addItem(item("App Management…", #selector(openApps)))
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Glint", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    private func item(_ title: String, _ sel: Selector, key: String = "") -> NSMenuItem {
        let it = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        it.target = self
        return it
    }

    @objc func showSwitcher() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { Engine.shared.open(.press) }
    }
    @objc func setMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let m = UIMode(rawValue: raw) { Prefs.shared.mode = m }
    }
    @objc func openPrefs() { PrefsWindowController.shared.show(.general) }
    @objc func openApps() { PrefsWindowController.shared.show(.apps) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
