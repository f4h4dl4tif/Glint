import AppKit
import SwiftUI
import ServiceManagement

enum PrefsTab: Hashable { case general, triggers, apps }

final class PrefsWindowController {
    static let shared = PrefsWindowController()
    private var window: NSWindow?
    private let selection = TabSelection()

    func show(_ tab: PrefsTab = .general) {
        selection.tab = tab
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 560),
                             styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Glint"
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: PrefsView(sel: selection))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

final class TabSelection: ObservableObject { @Published var tab: PrefsTab = .general }

struct PrefsView: View {
    @ObservedObject var sel: TabSelection
    var body: some View {
        TabView(selection: $sel.tab) {
            GeneralTab().tabItem { Label("General", systemImage: "circle.hexagongrid") }.tag(PrefsTab.general)
            TriggersTab().tabItem { Label("Triggers", systemImage: "cursorarrow.click.2") }.tag(PrefsTab.triggers)
            AppsTab().tabItem { Label("App Management", systemImage: "square.grid.3x3") }.tag(PrefsTab.apps)
        }
        .padding(.top, 8)
        .frame(width: 640, height: 560)
    }
}

// MARK: General

struct GeneralTab: View {
    @ObservedObject var p = Prefs.shared
    @StateObject private var m = GeneralModel()
    private let timer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: m.axTrusted ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(m.axTrusted ? .green : .orange).font(.title2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.axTrusted ? "Accessibility access granted" : "Accessibility access needed").bold()
                        Text("Needed to catch the middle mouse button and keys from any app.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !m.axTrusted {
                        Button("Open Settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                    }
                }
            }
            Section("Appearance") {
                Picker("Style", selection: $p.mode) {
                    ForEach(UIMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(p.mode.blurb).font(.caption).foregroundStyle(.secondary)
                Picker("Size", selection: $p.size) {
                    ForEach(UISize.allCases) { Text($0.title).tag($0) }
                }
                Picker("Animation speed", selection: $p.speed) {
                    ForEach(AnimSpeed.allCases) { Text($0.title).tag($0) }
                }
                if GlassSupport.available {
                    Toggle("Liquid Glass theme", isOn: $p.glassTheme)
                    Text("Use Liquid Glass for the switcher's disc, cards and hub.").font(.caption).foregroundStyle(.secondary)
                } else {
                    Toggle("Liquid Glass theme", isOn: .constant(false)).disabled(true)
                    Text("Requires macOS 26.").font(.caption).foregroundStyle(.secondary)
                }
                Button("Preview") { Engine.shared.open(.press) }
            }
            Section("Learning") {
                Text("Glint learns which apps you use most and puts them first. Pinned apps always come first, in your order.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Reset learned usage") { Catalog.shared.resetLearning() }
            }
            Section("System") {
                Toggle("Launch at login", isOn: $m.loginOn)
                    .onChange(of: m.loginOn) { _, on in
                        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                        catch { NSSound.beep(); m.loginOn = SMAppService.mainApp.status == .enabled }
                    }
            }
            Section("How to use") {
                VStack(alignment: .leading, spacing: 6) {
                    tip("computermouse", "Press the middle mouse button: apps fan out around the pointer. Move toward one and release, or click it.")
                    tip("command", "Hold the trigger key and type the first letter of an app. Release to switch.")
                    tip("character.cursor.ibeam", "Type first letters, middle letters, acronyms (\"vsc\") or a name that sounds similar. Tap the same letter again to cycle.")
                    tip("hand.tap", "Click or tap the trigger quickly to keep it open (Press Mode). Repeat the trigger or press Esc to close.")
                    tip("arrow.left.and.right", "Arrow keys or Tab move between apps. Return switches. Typing an app that isn't running launches it.")
                }
                .font(.callout)
            }
        }
        .formStyle(.grouped)
        .onReceive(timer) { _ in m.axTrusted = AXIsProcessTrusted() }
    }

    private func tip(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).frame(width: 18).foregroundStyle(.secondary)
            Text(text)
        }
    }
}

// MARK: Triggers

struct TriggersTab: View {
    @ObservedObject var p = Prefs.shared
    var body: some View {
        Form {
            Section("Mouse") {
                Toggle("Middle mouse button", isOn: $p.middleMouse)
                Text("Hold to open around the pointer, aim and release. A quick click keeps it open.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Modifier key") {
                Picker("Key", selection: $p.triggerKey) {
                    ForEach(TriggerKey.allCases) { Text($0.title).tag($0) }
                }
                Picker("Behavior", selection: $p.triggerStyle) {
                    ForEach(TriggerStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(p.triggerKey == .none)
                Text(styleHelp).font(.caption).foregroundStyle(.secondary)
            }
            Section("Global shortcut") {
                ShortcutRecorder()
                Text("A key combination that opens Glint in Press Mode, e.g. ⌥Space.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Trackpad") {
                Picker("Gesture", selection: $p.gesture) {
                    ForEach(GestureTrigger.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: p.gesture) { _, _ in GestureMonitor.shared.startIfNeeded() }
                Text("Tap the trackpad quickly with that many fingers. Three-finger tap may clash with macOS's Look Up gesture.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    var styleHelp: String {
        switch p.triggerStyle {
        case .hold: return "Hold the key, type a letter, release to switch. A quick tap keeps Glint open."
        case .tap: return "Tap the key on its own to open, tap again to close."
        case .doubleTap: return "Double-tap the key to open, double-tap again to close."
        }
    }
}

struct ShortcutRecorder: View {
    @ObservedObject var p = Prefs.shared
    @StateObject private var r = RecorderModel()

    var body: some View {
        HStack {
            Text("Shortcut")
            Spacer()
            Button(r.recording ? "Press keys…" : (p.shortcut?.display ?? "Record Shortcut")) {
                r.recording ? stop() : start()
            }
            .buttonStyle(.bordered)
            if p.shortcut != nil && !r.recording {
                Button { p.shortcut = nil } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless)
            }
        }
        .onDisappear { stop() }
    }

    private func start() {
        r.recording = true
        p.isRecording = true
        r.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { ev in
            if ev.keyCode == 53 { stop(); return nil }
            var mods: UInt64 = 0
            if ev.modifierFlags.contains(.command) { mods |= CGEventFlags.maskCommand.rawValue }
            if ev.modifierFlags.contains(.option) { mods |= CGEventFlags.maskAlternate.rawValue }
            if ev.modifierFlags.contains(.control) { mods |= CGEventFlags.maskControl.rawValue }
            if ev.modifierFlags.contains(.shift) { mods |= CGEventFlags.maskShift.rawValue }
            guard mods != 0 else { NSSound.beep(); return nil }
            p.shortcut = Shortcut(keyCode: Int64(ev.keyCode), mods: mods)
            stop()
            return nil
        }
    }

    private func stop() {
        r.recording = false
        p.isRecording = false
        if let m = r.monitor { NSEvent.removeMonitor(m) }
        r.monitor = nil
    }
}

// MARK: App Management

struct AppsTab: View {
    @ObservedObject var p = Prefs.shared
    @StateObject private var m = AppsModel()

    var filtered: [AppEntry] {
        let base = m.all.filter { !p.pinned.contains($0.id) }
        guard !m.search.isEmpty else { return base }
        let q = m.search.lowercased()
        return base.filter { Catalog.matchScore(q, $0.name) != nil }
            .sorted { (Catalog.matchScore(q, $0.name) ?? 0) > (Catalog.matchScore(q, $1.name) ?? 0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search apps", text: $m.search).textFieldStyle(.plain)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary))
            .padding([.horizontal, .top], 14)
            .padding(.bottom, 6)

            List {
                Section {
                    if p.pinned.isEmpty {
                        Text("Pin apps to always show them in the switcher, even when they're not running. Drag to set their order.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(p.pinned, id: \.self) { id in
                        if let e = Catalog.shared.entry(forID: id) { AppRow(entry: e) }
                    }
                    .onMove { p.pinned.move(fromOffsets: $0, toOffset: $1) }
                } header: { Text("Pinned (in order)") }

                Section {
                    ForEach(filtered) { AppRow(entry: $0) }
                } header: { Text("All apps") }
            }
            .listStyle(.inset)

            HStack {
                Text("Key: type a letter to jump straight to that app. Hide: never show it.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Rescan") { Catalog.shared.scanInstalled(); DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { reload() } }
            }
            .padding(10)
        }
        .onAppear(perform: reload)
    }

    private func reload() {
        m.all = Catalog.shared.allApps().sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

struct AppRow: View {
    let entry: AppEntry
    @ObservedObject var p = Prefs.shared

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: Catalog.shared.icon(for: entry)).resizable().frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(entry.name).lineLimit(1)
                if entry.isRunning { Text("Running").font(.caption2).foregroundStyle(.secondary) }
            }
            Spacer()
            TextField("Key", text: Binding(
                get: { (p.keyBinds[entry.id] ?? "").uppercased() },
                set: { p.bindKey($0.isEmpty ? "" : String($0.suffix(1)), to: entry.id) }))
                .multilineTextAlignment(.center)
                .frame(width: 44)
                .textFieldStyle(.roundedBorder)
            Toggle("Pin", isOn: Binding(get: { p.pinned.contains(entry.id) }, set: { _ in p.togglePin(entry.id) }))
                .toggleStyle(.checkbox)
            Toggle("Hide", isOn: Binding(get: { p.hidden.contains(entry.id) }, set: { _ in p.toggleHidden(entry.id) }))
                .toggleStyle(.checkbox)
        }
        .opacity(p.hidden.contains(entry.id) ? 0.5 : 1)
    }
}

final class GeneralModel: ObservableObject {
    @Published var axTrusted = AXIsProcessTrusted()
    @Published var loginOn = SMAppService.mainApp.status == .enabled
}
final class RecorderModel: ObservableObject {
    @Published var recording = false
    var monitor: Any?
}
final class AppsModel: ObservableObject {
    @Published var search = ""
    @Published var all: [AppEntry] = []
}
