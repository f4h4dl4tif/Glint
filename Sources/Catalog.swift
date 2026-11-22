import AppKit

struct AppEntry: Identifiable, Hashable {
    let id: String          // bundle id, else path, else pid
    let name: String
    let path: String?
    let bundleID: String?
    var pid: pid_t?
    var isRunning: Bool { pid != nil }
}

/// Knows every app (running + installed), learns usage, ranks and fuzzy-matches.
final class Catalog {
    static let shared = Catalog()
    private let prefs = Prefs.shared
    private(set) var installed: [String: AppEntry] = [:]
    private var iconCache: [String: NSImage] = [:]
    private let halfLife: Double = 3 * 24 * 3600

    // MARK: Tracking / learning

    func startTracking() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            self?.record(Catalog.id(for: app))
        }
        scanInstalled()
        Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in self?.scanInstalled() }
    }

    func record(_ id: String) {
        let now = Date().timeIntervalSince1970
        let s = decayedScore(id, now: now) + 1
        prefs.usage[id] = [s, now]
    }

    private func decayedScore(_ id: String, now: Double) -> Double {
        guard let u = prefs.usage[id], u.count == 2 else { return 0 }
        return u[0] * pow(0.5, (now - u[1]) / halfLife)
    }

    func rank(_ id: String) -> Double {
        let now = Date().timeIntervalSince1970
        var r = decayedScore(id, now: now)
        if let last = prefs.usage[id]?.last, now - last < 3600 { r += 1.5 * (1 - (now - last) / 3600) }
        return r
    }

    func resetLearning() { prefs.usage = [:] }

    // MARK: Entries

    static func id(for app: NSRunningApplication) -> String {
        app.bundleIdentifier ?? app.bundleURL?.path ?? "pid:\(app.processIdentifier)"
    }

    private func entry(for app: NSRunningApplication) -> AppEntry {
        AppEntry(id: Catalog.id(for: app), name: Catalog.clean(app.localizedName ?? app.bundleURL?.deletingPathExtension().lastPathComponent ?? "App"),
                 path: app.bundleURL?.path, bundleID: app.bundleIdentifier, pid: app.processIdentifier)
    }

    func runningEntries() -> [AppEntry] {
        let me = ProcessInfo.processInfo.processIdentifier
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != me }
            .map(entry(for:))
            .filter { seen.insert($0.id).inserted }
    }

    func entry(forID id: String) -> AppEntry? {
        if let r = runningEntries().first(where: { $0.id == id }) { return r }
        if let e = installed[id] { return e }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return makeEntry(url: url) }
        if FileManager.default.fileExists(atPath: id) { return makeEntry(url: URL(fileURLWithPath: id)) }
        return nil
    }

    /// The default ring: pinned apps (in the user's order, running or not), then running apps by learned usage.
    func wheelApps(limit: Int = 24) -> [AppEntry] {
        let running = runningEntries()
        let runningByID = Dictionary(running.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var result: [AppEntry] = []
        for id in prefs.pinned where !prefs.hidden.contains(id) {
            if let e = runningByID[id] ?? entry(forID: id) { result.append(e) }
        }
        let pinnedSet = Set(prefs.pinned)
        let rest = running.filter { !pinnedSet.contains($0.id) && !prefs.hidden.contains($0.id) }
            .sorted { rank($0.id) > rank($1.id) }
        result.append(contentsOf: rest)
        return Array(result.prefix(limit))
    }

    /// Everything the user could switch to or launch (for search and the App Management screen).
    func allApps() -> [AppEntry] {
        var map = installed
        for r in runningEntries() { map[r.id] = r }
        return Array(map.values)
    }

    func icon(for e: AppEntry) -> NSImage {
        if let c = iconCache[e.id] { return c }
        var img: NSImage?
        if let pid = e.pid, let app = NSRunningApplication(processIdentifier: pid) { img = app.icon }
        if img == nil, let p = e.path { img = NSWorkspace.shared.icon(forFile: p) }
        let result = img ?? NSWorkspace.shared.icon(for: .application)
        iconCache[e.id] = result
        return result
    }

    func badge(for e: AppEntry) -> String {
        (prefs.keyBinds[e.id] ?? String(e.name.prefix(1))).uppercased()
    }

    // MARK: Installed apps scan (incl. Steam, Chrome/Safari web apps)

    func scanInstalled() {
        DispatchQueue.global(qos: .utility).async {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let roots: [(String, Int)] = [
                ("/Applications", 2), ("/System/Applications", 2),
                ("/System/Library/CoreServices/Applications", 1),
                ("\(home)/Applications", 3),
                ("\(home)/Library/Application Support/Steam/steamapps/common", 3),
                ("/Applications/Setapp", 1),
            ]
            var found: [String: AppEntry] = [:]
            for (root, depth) in roots { Catalog.walk(root, depth: depth, into: &found) }
            if let finder = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder"),
               let e = Catalog.makeEntryStatic(url: finder) { found[e.id] = e }
            DispatchQueue.main.async { self.installed = found }
        }
    }

    private static func walk(_ dir: String, depth: Int, into found: inout [String: AppEntry]) {
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
        for item in items where !item.hasPrefix(".") {
            let path = (dir as NSString).appendingPathComponent(item)
            if item.hasSuffix(".app") {
                if let e = makeEntryStatic(url: URL(fileURLWithPath: path)), found[e.id] == nil { found[e.id] = e }
            } else if depth > 0 {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                    walk(path, depth: depth - 1, into: &found)
                }
            }
        }
    }

    private func makeEntry(url: URL) -> AppEntry? { Catalog.makeEntryStatic(url: url) }

    private static func makeEntryStatic(url: URL) -> AppEntry? {
        let bundle = Bundle(url: url)
        let bid = bundle?.bundleIdentifier
        if let info = bundle?.infoDictionary, (info["LSBackgroundOnly"] as? Bool) == true { return nil }
        var name = FileManager.default.displayName(atPath: url.path)
        if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
        return AppEntry(id: bid ?? url.path, name: clean(name), path: url.path, bundleID: bid, pid: nil)
    }

    // MARK: Fuzzy search — first letters, middle letters, acronyms, similar-sounding names

    func search(_ query: String, limit: Int) -> [AppEntry] {
        let q = query.lowercased()
        guard !q.isEmpty else { return wheelApps(limit: limit) }
        let pinnedSet = Set(prefs.pinned)
        var pool: [String: AppEntry] = installed
        for r in runningEntries() { pool[r.id] = r }
        for id in prefs.pinned where pool[id] == nil { if let e = entry(forID: id) { pool[id] = e } }
        var scored: [(AppEntry, Double)] = []
        for e in pool.values where !prefs.hidden.contains(e.id) {
            guard let m = Catalog.matchScore(q, e.name) else { continue }
            var s = Double(m)
            if e.isRunning { s += 25 }
            if pinnedSet.contains(e.id) { s += 15 }
            s += min(20, rank(e.id) * 2)
            scored.append((e, s))
        }
        // Same app installed in two places (e.g. system copies) → keep the best-scoring one.
        var seenNames = Set<String>()
        return scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.name < $1.0.name }
            .filter { seenNames.insert($0.0.name.lowercased()).inserted }
            .prefix(limit).map(\.0)
    }

    /// Strip invisible direction marks and other leading/trailing junk some apps put in their names (e.g. "\u{200E}WhatsApp").
    static func clean(_ name: String) -> String {
        let junk = CharacterSet(charactersIn: "\u{200E}\u{200F}\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}\u{FEFF}")
            .union(.whitespacesAndNewlines).union(.controlCharacters)
        let scalars = name.unicodeScalars.filter { !junk.contains($0) || $0 == " " }
        let s = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? name : s
    }

    static func words(_ name: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var prevLower = false
        for ch in name {
            if ch.isLetter || ch.isNumber {
                if ch.isUppercase && prevLower && !cur.isEmpty { out.append(cur); cur = "" }
                cur.append(ch)
                prevLower = ch.isLowercase
            } else {
                if !cur.isEmpty { out.append(cur) }
                cur = ""; prevLower = false
            }
        }
        if !cur.isEmpty { out.append(cur) }
        return out.map { $0.lowercased() }
    }

    static func matchScore(_ q: String, _ name: String) -> Int? {
        let n = name.lowercased()
        if n == q { return 120 }
        if n.hasPrefix(q) { return 100 - min(20, n.count - q.count) }
        let ws = words(name)
        if ws.dropFirst().contains(where: { $0.hasPrefix(q) }) { return 80 }
        let acronym = String(ws.compactMap(\.first))
        if q.count >= 2 && acronym.hasPrefix(q) { return 75 }
        if n.contains(q) { return 55 }
        if isSubsequence(q, of: n) && q.count >= 2 { return 35 }
        if q.count >= 3 {
            let sq = soundex(q)
            if ws.contains(where: { soundex($0) == sq }) { return 25 }
            if ws.contains(where: { levenshtein(q, String($0.prefix(q.count + 1))) <= (q.count >= 5 ? 2 : 1) }) { return 20 }
        }
        return nil
    }

    static func isSubsequence(_ q: String, of s: String) -> Bool {
        var i = s.startIndex
        for c in q {
            guard let f = s[i...].firstIndex(of: c) else { return false }
            i = s.index(after: f)
        }
        return true
    }

    static func soundex(_ s: String) -> String {
        let map: [Character: Character] = ["b": "1", "f": "1", "p": "1", "v": "1",
            "c": "2", "g": "2", "j": "2", "k": "2", "q": "2", "s": "2", "x": "2", "z": "2",
            "d": "3", "t": "3", "l": "4", "m": "5", "n": "5", "r": "6"]
        let letters = s.lowercased().filter(\.isLetter)
        guard let first = letters.first else { return "" }
        var out = String(first).uppercased()
        var last = map[first]
        for c in letters.dropFirst() {
            let code = map[c]
            if let code, code != last { out.append(code) }
            if c != "h" && c != "w" { last = code }
            if out.count == 4 { break }
        }
        return out.padding(toLength: 4, withPad: "0", startingAt: 0)
    }

    static func levenshtein(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[b.count]
    }

    // MARK: Switching / launching

    func activate(_ e: AppEntry) {
        if let pid = e.pid, let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated {
            if app.isHidden { app.unhide() }
            if #available(macOS 14.0, *) { NSApp.yieldActivation(to: app) }
            app.activate(options: [.activateAllWindows])
            if !Catalog.hasOnScreenWindows(pid) {
                reopen(app.bundleURL)          // closed or minimized → ask the app to show a window
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { if !app.isActive { self.reopen(app.bundleURL) } }
            }
        } else if let p = e.path {
            reopen(URL(fileURLWithPath: p))
        } else if let b = e.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b) {
            reopen(url)
        }
    }

    private func reopen(_ url: URL?) {
        guard let url else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg)
    }

    static func hasOnScreenWindows(_ pid: pid_t) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return true }
        return list.contains { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }
    }
}
