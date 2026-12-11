import AppKit
import ApplicationServices
import Combine

/// Zen: one switch for the whole desktop. Ledge keeps the state in a small file and tells every app that listens
/// (Lumen, NotchPad) with a distributed notification; each app then quiets itself.
///
/// Plain Zen: the strip shows only what helps you work, and distracting apps are closed and kept closed.
/// Zen with a task ("ACT prep"): also, every other app is hidden until you come back, Lumen keeps only the tabs for
/// the task, and (if you ask) Claude suggests which sites and apps the task needs.
///
/// The contract the other apps follow:
/// - `~/Library/Application Support/DeskZen/state.json`:
///   `{"on": true, "since": <epoch ms>, "task": "ACT prep", "allow": ["wiley.com"], "music": true}` (missing = off;
///   task, allow and music are optional).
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
    }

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
            self.close(app)
        }.store(in: &bag)
        if on { closeDistractions() }
    }

    /// Start Zen. With a task, other apps are hidden and (if `ask`) Claude is asked what the task needs; its
    /// answer arrives a few seconds later and is added to the state.
    func start(task: String, music: Bool, ask: Bool) {
        let t = task.trimmingCharacters(in: .whitespacesAndNewlines)
        publish(State(on: true, task: t, allow: [], music: music))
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
        let ending = state.on && !s.on
        apply(s)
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

    private func close(_ app: NSRunningApplication) {
        guard let name = app.localizedName, Zen.blocks(name, list: Store.shared.config.zenApps), app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        app.terminate()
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
        return State(on: obj["on"] as? Bool ?? false, task: obj["task"] as? String ?? "", allow: obj["allow"] as? [String] ?? [], music: obj["music"] as? Bool ?? false)
    }

    static func write(_ file: URL, _ s: State) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var obj: [String: Any] = ["on": s.on, "since": Int(Date().timeIntervalSince1970 * 1000)]
        if s.on {
            if !s.task.isEmpty { obj["task"] = s.task }
            if !s.allow.isEmpty { obj["allow"] = s.allow }
            if s.music { obj["music"] = true }
        }
        if let data = try? JSONSerialization.data(withJSONObject: obj) { try? data.write(to: file, options: .atomic) }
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
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = ["-p", prompt]
            p.currentDirectoryURL = FileManager.default.temporaryDirectory
            // Use the account the tool is signed in with, not a key that happens to be in the environment.
            var env = ProcessInfo.processInfo.environment
            for key in env.keys where key.hasPrefix("ANTHROPIC_") || key.hasPrefix("CLAUDE") { env[key] = nil }
            p.environment = env
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            p.standardInput = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return DispatchQueue.main.async { done(nil) } }
            // Give up after a while rather than hold the session.
            DispatchQueue.global().asyncAfter(deadline: .now() + 40) { if p.isRunning { p.terminate() } }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let advice = parse(String(data: data, encoding: .utf8) ?? "")
            DispatchQueue.main.async { done(advice) }
        }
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
