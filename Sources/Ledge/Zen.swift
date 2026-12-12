import AppKit
import ApplicationServices
import Combine

/// Zen: one switch for the whole desktop. Ledge keeps the state in a small file and tells every app that listens
/// (Lumen, NotchPad) with a distributed notification; each app then quiets itself.
///
/// Any of the three apps can start or end it (NotchPad's focus timer and task list do; Lumen has a command), and
/// all three follow. Ledge's part: the strip shows only what helps you work, distracting apps are closed and kept
/// closed (each one turned back is written to the shared log), everything but the window you are working in is
/// dimmed, and a timed session ends itself.
/// Plain Zen: the above.
/// Zen with a task ("ACT prep"): also, every other app is hidden until you come back, Lumen keeps only the tabs for
/// the task, and (if you ask) Claude suggests which sites and apps the task needs.
///
/// The contract the other apps follow:
/// - `~/Library/Application Support/DeskZen/state.json`:
///   `{"on": true, "since": <epoch ms>, "task": "ACT prep", "until": <epoch ms>, "allow": ["wiley.com"], "music": true}`
///   (missing = off; everything but `on` is optional; `until` is when a timed session ends).
/// - `~/Library/Application Support/DeskZen/pulls.jsonl`: one line per distraction turned back while Zen is on,
///   `{"t": <epoch ms>, "app": "Ledge", "what": "Netflix"}`, appended by whichever app turned it back.
/// - Distributed notification `com.naman.zen.changed` whenever it changes (no payload: re-read the file). It can
///   come again during a session, when the suggested sites arrive.
final class Zen: ObservableObject {
    static let shared = Zen()
    static let notification = Notification.Name("com.naman.zen.changed")
    static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DeskZen/state.json")

    struct State: Equatable {
        var on = false
        var task = ""
        var allow: [String] = []
        var music = false
        /// Epoch milliseconds. `since` is when the session began; `until` (0 = none) is when a timed one ends.
        var since: Double = 0
        var until: Double = 0
    }
    static let pullsFile = file.deletingLastPathComponent().appendingPathComponent("pulls.jsonl")
    private var endTimer: Timer?

    @Published private(set) var state = State()
    var on: Bool { state.on }
    var task: String { state.task }

    /// Apps hidden when a task started, to bring back when it ends.
    private var hidden: [pid_t] = []
    /// Apps the task needs (by name), which stay.
    private var keepApps: [String] = []
    private var bag = Set<AnyCancellable>()

    private init() {
        state = Zen.read(Zen.file)
        // Another app (Lumen has its own Zen command) may flip it.
        DistributedNotificationCenter.default().publisher(for: Zen.notification).receive(on: RunLoop.main).sink { [weak self] _ in self?.sync() }.store(in: &bag)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification).sink { [weak self] note in
            guard let self, self.on, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            if self.close(app), let name = app.localizedName { Zen.logPull(what: name, to: Zen.pullsFile) }
        }.store(in: &bag)
        if on { closeDistractions(); armEnd(); ZenDim.shared.set(Store.shared.config.zenDim) }
    }

    /// Start Zen. With a task, other apps are hidden and (if `ask`) Claude is asked what the task needs; its
    /// answer arrives a few seconds later and is added to the state.
    func start(task: String, music: Bool, ask: Bool, minutes: Int = 0) {
        let t = task.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date().timeIntervalSince1970 * 1000
        publish(State(on: true, task: t, allow: [], music: music, since: now, until: minutes > 0 ? now + Double(minutes) * 60_000 : 0))
        beginTask(t, ask: ask)
    }

    /// A task session: hide the other apps and (if asked) find out what the task needs. Also runs when another app
    /// (NotchPad's task list) started the session.
    private func beginTask(_ t: String, ask: Bool) {
        guard !t.isEmpty else { return }
        hideOthers()
        guard ask else { return }
        ZenAdvisor.suggest(task: t) { [weak self] advice in
            guard let self, self.on, self.task == t, let advice else { return }
            self.keepApps = advice.apps
            var s = self.state
            s.allow = advice.sites
            self.publish(s)
            // Bring back anything hidden that the task turns out to need.
            for app in NSWorkspace.shared.runningApplications where self.hidden.contains(app.processIdentifier) {
                if let name = app.localizedName, Zen.blocks(name, list: advice.apps) { app.unhide() }
            }
        }
    }

    func stop() {
        publish(State())
        for app in NSWorkspace.shared.runningApplications where hidden.contains(app.processIdentifier) { app.unhide() }
        hidden = []
        keepApps = []
    }

    func toggle() { on ? stop() : start(task: "", music: false, ask: false) }

    private func publish(_ s: State) {
        Zen.write(Zen.file, s)
        DistributedNotificationCenter.default().postNotificationName(Zen.notification, object: nil, userInfo: nil, deliverImmediately: true)
        apply(s)
    }

    private func sync() {
        let s = Zen.read(Zen.file)
        guard s != state else { return }
        let ending = state.on && !s.on, starting = !state.on && s.on
        apply(s)
        if starting { beginTask(s.task, ask: Store.shared.config.zenAsk) }
        if ending {
            for app in NSWorkspace.shared.runningApplications where hidden.contains(app.processIdentifier) { app.unhide() }
            hidden = []
        }
    }

    private func apply(_ s: State) {
        let starting = s.on && !state.on
        state = s
        Store.shared.objectWillChange.send()  // the strip's tiles depend on it
        if starting { closeDistractions() }
        armEnd()
        ZenDim.shared.set(s.on && Store.shared.config.zenDim)
    }

    /// A timed session ends itself (NotchPad does the same; whichever gets there first).
    private func armEnd() {
        endTimer?.invalidate()
        endTimer = nil
        guard state.on, state.until > 0 else { return }
        let until = state.until
        let t = Timer(fire: Date(timeIntervalSince1970: until / 1000), interval: 0, repeats: false) { [weak self] _ in
            if let self, self.on, self.state.until == until { self.stop() }
        }
        RunLoop.main.add(t, forMode: .common)
        endTimer = t
    }

    /// The settings toggle changed while Zen is on.
    func dimChanged() { ZenDim.shared.set(on && Store.shared.config.zenDim) }

    /// One line in the shared log: a distraction was turned back.
    static func logPull(what: String, to file: URL) {
        guard let data = try? JSONSerialization.data(withJSONObject: ["t": Int(Date().timeIntervalSince1970 * 1000), "app": "Ledge", "what": what]) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
        guard let h = try? FileHandle(forWritingTo: file) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: data + Data("\n".utf8))
    }

    /// "31 min left", "12 min in": for the tile.
    static func clockText(_ s: State, now: Date) -> String {
        let ms = now.timeIntervalSince1970 * 1000
        if s.until > 0 { return "\(max(0, Int(((s.until - ms) / 60_000).rounded(.up))))m" }
        return s.since > 0 ? "\(max(0, Int((ms - s.since) / 60_000)))m" : ""
    }

    /// Hide every other app (their windows come back untouched when the task ends). The browser and the notch stay.
    private func hideOthers() {
        let stay = ["Lumen", "NotchPad", "Ledge"]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && !app.isHidden {
            guard let name = app.localizedName, !stay.contains(name), !Zen.blocks(name, list: keepApps), app.bundleIdentifier != Bundle.main.bundleIdentifier else { continue }
            if app.hide() { hidden.append(app.processIdentifier) }
        }
    }

    private func closeDistractions() {
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular { close(app) }
    }

    @discardableResult private func close(_ app: NSRunningApplication) -> Bool {
        guard let name = app.localizedName, Zen.blocks(name, list: Store.shared.config.zenApps), app.bundleIdentifier != Bundle.main.bundleIdentifier else { return false }
        app.terminate()
        return true
    }

    /// Does the list name this app? A list entry matches the whole name or a whole word of it, so "TV" matches
    /// "TV" and "Apple TV" but not "Activity Monitor".
    static func blocks(_ name: String, list: [String]) -> Bool {
        let words = name.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        return list.contains { entry in
            let e = entry.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            guard !e.isEmpty, e.count <= words.count else { return false }
            return (0...(words.count - e.count)).contains { Array(words[$0..<($0 + e.count)]) == e }
        }
    }

    static func read(_ file: URL) -> State {
        guard let data = try? Data(contentsOf: file), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return State() }
        guard obj["on"] as? Bool == true else { return State() }
        return State(on: true, task: obj["task"] as? String ?? "", allow: obj["allow"] as? [String] ?? [], music: obj["music"] as? Bool ?? false,
                     since: obj["since"] as? Double ?? 0, until: obj["until"] as? Double ?? 0)
    }

    static func write(_ file: URL, _ s: State) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var obj: [String: Any] = ["on": s.on, "since": Int(s.on && s.since > 0 ? s.since : Date().timeIntervalSince1970 * 1000)]
        if s.on {
            if s.until > 0 { obj["until"] = Int(s.until) }
            if !s.task.isEmpty { obj["task"] = s.task }
            if !s.allow.isEmpty { obj["allow"] = s.allow }
            if s.music { obj["music"] = true }
        }
        if let data = try? JSONSerialization.data(withJSONObject: obj) { try? data.write(to: file, options: .atomic) }
    }
}

/// Zen dims everything but the window you are working in: a see-through black sheet on every screen, kept just
/// under the front window. Clicks pass through it. The dock and the notch sit above it and stay bright.
final class ZenDim {
    static let shared = ZenDim()
    static let strength: CGFloat = 0.5
    private var sheets: [NSWindow] = []
    private var timer: Timer?
    private var under: Int = -1

    func set(_ on: Bool) {
        if on, sheets.isEmpty {
            for screen in NSScreen.screens {
                let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
                w.isOpaque = false
                w.backgroundColor = NSColor.black.withAlphaComponent(ZenDim.strength)
                w.hasShadow = false
                w.ignoresMouseEvents = true
                w.isReleasedWhenClosed = false
                w.level = .normal
                w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
                w.alphaValue = 0
                sheets.append(w)
            }
            under = -1
            place()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.6
                for w in sheets { w.animator().alphaValue = 1 }
            }
            // The front window changes without any notice Ledge can subscribe to: look a few times a second.
            let t = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in self?.place() }
            t.tolerance = 0.1
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !on, !sheets.isEmpty {
            timer?.invalidate()
            timer = nil
            let old = sheets
            sheets = []
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.4
                for w in old { w.animator().alphaValue = 0 }
            }, completionHandler: { for w in old { w.close() } })
        }
    }

    /// The front app's top ordinary window, from the window list (front to back).
    static func frontWindow(in list: [[String: Any]], pid: pid_t) -> Int? {
        for w in list {
            guard w[kCGWindowLayer as String] as? Int == 0, (w[kCGWindowOwnerPID as String] as? Int).map({ pid_t($0) }) == pid,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let b = w[kCGWindowBounds as String] as? [String: Any], (b["Width"] as? Double ?? 0) >= 120, (b["Height"] as? Double ?? 0) >= 80,
                  let n = w[kCGWindowNumber as String] as? Int else { continue }
            return n
        }
        return nil
    }

    /// Diagnostics (`LEDGE_DIM_TEST=<file>`): dim for two seconds and write where the sheet sits in the window order.
    func probe(to path: String) {
        set(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            let normal = list.filter { $0[kCGWindowLayer as String] as? Int == 0 }.compactMap { $0[kCGWindowNumber as String] as? Int }
            let mine = self.sheets.map(\.windowNumber)
            let line = "front=\(self.under) sheets=\(mine) normalOrder=\(normal.prefix(6).map { mine.contains($0) ? "SHEET" : "\($0)" })\n"
            try? line.write(toFile: path, atomically: true, encoding: .utf8)
            self.set(Zen.shared.on && Store.shared.config.zenDim)
        }
    }

    private func place() {
        guard !sheets.isEmpty else { return }
        // The screens may have changed: start again with the right sheets.
        if sheets.count != NSScreen.screens.count { set(false); set(true); return }
        let mine = Set(sheets.map(\.windowNumber))
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [])
            .filter { !mine.contains($0[kCGWindowNumber as String] as? Int ?? -1) }
        let front = NSWorkspace.shared.frontmostApplication.flatMap { ZenDim.frontWindow(in: list, pid: $0.processIdentifier) } ?? 0
        guard front != under || sheets.contains(where: { !$0.isVisible }) else { return }
        under = front
        for w in sheets {
            if front > 0 { w.order(.below, relativeTo: front) } else { w.orderFrontRegardless() }
        }
    }
}

/// Other apps ask Ledge for things with distributed notifications (NotchPad's round buttons do).
enum Remote {
    /// The words of a plan change sent from outside: trimmed, and nothing empty or absurdly long.
    static func planWords(_ text: String?) -> String? {
        let t = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty || t.count > 600 ? nil : t
    }

    private static var bag = Set<AnyCancellable>()

    static func start() {
        let center = DistributedNotificationCenter.default()
        center.publisher(for: .init("com.naman.ledge.launcher")).receive(on: RunLoop.main).sink { _ in Launcher.shared.open() }.store(in: &bag)
        center.publisher(for: .init("com.naman.ledge.settings")).receive(on: RunLoop.main).sink { _ in SettingsWindow.shared.show() }.store(in: &bag)
        center.publisher(for: .init("com.naman.ledge.plan")).receive(on: RunLoop.main).sink { _ in PlanWindow.shared.show() }.store(in: &bag)
        // `desk plan change <words>` (you, or an assistant working the Mac): the same as typing in the panel's
        // "Change the plan" box. The panel opens so the change is seen happening.
        center.publisher(for: .init("com.naman.ledge.plan.change")).receive(on: RunLoop.main).sink { note in
            guard let words = Remote.planWords(note.object as? String) else { return }
            PlanWindow.shared.show()
            Planner.shared.make(words)
        }.store(in: &bag)
    }
}

/// Asks Claude (the `claude` command-line tool on this Mac, with your own account) which websites and Mac apps a
/// task needs. Only the task text you typed is sent. No tool found, no answer in time, or an answer that is not
/// what was asked for: nil, and Zen carries on without suggestions.
enum ZenAdvisor {
    struct Advice: Equatable {
        var sites: [String]
        var apps: [String]
    }

    static let tool: String? = ["/.local/bin/claude", "/.claude/local/claude"].map { NSHomeDirectory() + $0 }.appending(contentsOf: ["/opt/homebrew/bin/claude", "/usr/local/bin/claude"]).first { FileManager.default.isExecutableFile(atPath: $0) }

    static func suggest(task: String, done: @escaping (Advice?) -> Void) {
        guard let tool else { return done(nil) }
        let prompt = "Someone is about to do focused work on this: \(task.prefix(200)). Reply with ONLY a JSON object, no prose, of the form {\"sites\": [up to 6 bare website domains they are likely to need, like \"wiley.com\"], \"apps\": [up to 4 names of Mac apps they are likely to need]}."
        _ = tool
        ClaudeTool.run(prompt, model: "haiku", timeout: 40) { text in done(text.flatMap(parse)) }
    }

    /// The first JSON object in the reply, cleaned: bare lower-case domains, plain app names.
    static func parse(_ reply: String) -> Advice? {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let obj = try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8)) as? [String: Any] else { return nil }
        let sites = (obj["sites"] as? [String] ?? []).compactMap { raw -> String? in
            var s = raw.lowercased().trimmingCharacters(in: .whitespaces)
            for prefix in ["https://", "http://", "www."] where s.hasPrefix(prefix) { s.removeFirst(prefix.count) }
            s = String(s.split(separator: "/").first ?? "")
            return s.contains(".") && s.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }) ? s : nil
        }
        let apps = (obj["apps"] as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0.count < 40 }
        guard !sites.isEmpty || !apps.isEmpty else { return nil }
        return Advice(sites: Array(sites.prefix(6)), apps: Array(apps.prefix(4)))
    }
}

private extension Array {
    func appending(contentsOf other: [Element]) -> [Element] { self + other }
}

/// Minimised windows of every app, read through Accessibility (the Dock is the only other place they show).
final class MinimizedWindows: ObservableObject {
    static let shared = MinimizedWindows()

    struct Item: Identifiable {
        let id = UUID()
        let appName: String
        let appPath: String
        let title: String
        let pid: pid_t
        let element: AXUIElement
    }

    @Published private(set) var items: [Item] = []
    /// Whether macOS lets Ledge read other apps' windows (checked again every few seconds, so granting it shows up without a restart).
    @Published private(set) var trusted = AXIsProcessTrusted()
    private var timer: Timer?

    private init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 1
    }

    func refresh() {
        let now = AXIsProcessTrusted()
        if now != trusted { trusted = now }
        guard trusted else {
            if !items.isEmpty { items = [] }
            return
        }
        var found: [Item] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &value) == .success, let wins = value as? [AXUIElement] else { continue }
            for w in wins {
                var mini: CFTypeRef?
                guard AXUIElementCopyAttributeValue(w, kAXMinimizedAttribute as CFString, &mini) == .success, (mini as? Bool) == true else { continue }
                var title: CFTypeRef?
                AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &title)
                found.append(Item(appName: app.localizedName ?? "", appPath: app.bundleURL?.path ?? "", title: title as? String ?? "", pid: app.processIdentifier, element: w))
            }
        }
        if found.map({ "\($0.pid):\($0.title)" }) != items.map({ "\($0.pid):\($0.title)" }) { items = found }
    }

    /// Bring a window back and its app forward.
    func restore(_ item: Item) {
        AXUIElementSetAttributeValue(item.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        AXUIElementPerformAction(item.element, kAXRaiseAction as CFString)
        NSRunningApplication(processIdentifier: item.pid)?.activate(options: [])
        refresh()
    }
}
