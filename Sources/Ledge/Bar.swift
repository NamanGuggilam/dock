import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The Claude bar: Command-Space puts one floating glass field on the screen (where Spotlight and Siri are on
/// macOS 27). Type to find an app, a file or an action, or ask Claude in plain words; the answer appears under the
/// field and you can keep asking. Command-1 to Command-4 narrow it to Apps, Files, Actions or Clipboard, as
/// Spotlight's do. Drag it anywhere; it comes back where you left it.

enum BarMode: Int, CaseIterable {
    case all = 0, apps, files, actions, clipboard

    var name: String { ["All", "Apps", "Files", "Actions", "Clipboard"][rawValue] }
    var symbol: String { ["sparkle", "square.grid.2x2", "folder", "bolt", "doc.on.clipboard"][rawValue] }
    var placeholder: String {
        switch self {
        case .all: return Assistant.available ? "Search or ask Claude" : "Search"
        case .apps: return "Search apps"
        case .files: return "Search files"
        case .actions: return "Search actions"
        case .clipboard: return "Search what you copied"
        }
    }

    /// Command-1 is Apps, Command-2 Files, Command-3 Actions, Command-4 Clipboard.
    static func forDigit(_ n: Int) -> BarMode? { (1...4).contains(n) ? BarMode(rawValue: n) : nil }
}

/// Something the bar can do by itself, listed under Actions.
struct BarAction: Identifiable, Equatable {
    enum Run: Equatable {
        case perform(Assistant.Action)
        /// Put the start of a request in the field for you to finish ("remind me to ").
        case fill(String)
        case ask(String)
        /// One of your own shortcuts from the Shortcuts app.
        case shortcut(String)
        case special(String)
    }

    let id: String
    let title: String
    let symbol: String
    var words = ""
    let run: Run
}

enum BarActions {
    static let builtIn: [BarAction] = {
        var a: [BarAction] = [
            BarAction(id: "brief", title: "Morning Brief", symbol: "sun.max", words: "day today daily", run: .ask("morning brief")),
            BarAction(id: "plan", title: "Plan My Day", symbol: "list.bullet.clipboard", words: "today schedule tasks to do todo morning", run: .special("plan")),
            BarAction(id: "zen", title: "Start Zen", symbol: "leaf", words: "focus", run: .perform(.zen(task: ""))),
            BarAction(id: "zenoff", title: "End Zen", symbol: "leaf", words: "focus stop", run: .perform(.zenOff)),
            BarAction(id: "playpause", title: "Play or Pause", symbol: "playpause", words: "music song", run: .special("playpause")),
            BarAction(id: "next", title: "Next Track", symbol: "forward.end", words: "skip music song", run: .perform(.media("next"))),
            BarAction(id: "previous", title: "Previous Track", symbol: "backward.end", words: "music song", run: .perform(.media("previous"))),
            BarAction(id: "mute", title: "Mute", symbol: "speaker.slash", words: "volume sound", run: .perform(.volume(0))),
            BarAction(id: "dark", title: "Switch Dark Mode", symbol: "circle.lefthalf.filled", words: "light appearance", run: .special("dark")),
            BarAction(id: "awake", title: "Keep the Mac Awake (on or off)", symbol: "cup.and.saucer", words: "coffee sleep", run: .special("awake")),
            BarAction(id: "displaysleep", title: "Turn the Display Off", symbol: "moon", words: "sleep screen", run: .special("displaysleep")),
            BarAction(id: "screenshot", title: "Take a Screenshot", symbol: "camera.viewfinder", words: "capture screen", run: .special("screenshot")),
            BarAction(id: "allapps", title: "Show All Apps", symbol: "square.grid.3x3", words: "launcher launchpad grid", run: .special("allapps")),
            BarAction(id: "manager", title: "Dock Settings", symbol: "gearshape", words: "ledge manager widgets edit customize preferences", run: .special("manager")),
            BarAction(id: "reminder", title: "New Reminder…", symbol: "checklist", words: "remind todo", run: .fill("remind me to ")),
            BarAction(id: "event", title: "New Calendar Event…", symbol: "calendar.badge.plus", run: .fill("add to my calendar ")),
            BarAction(id: "note", title: "New Note…", symbol: "note.text", run: .fill("make a note called ")),
            BarAction(id: "email", title: "Draft an Email…", symbol: "envelope", words: "mail", run: .fill("draft an email to ")),
            BarAction(id: "text", title: "Text Someone…", symbol: "message", words: "message imessage", run: .fill("text ")),
            BarAction(id: "research", title: "Research…", symbol: "sparkles", words: "claude", run: .fill("research ")),
            BarAction(id: "inbox", title: "What's New in My Inbox", symbol: "envelope.badge", words: "gmail email mail unread google", run: .ask("What is new in my inbox today?")),
            BarAction(id: "today", title: "What's on My Calendar Today", symbol: "calendar", words: "google schedule events", run: .ask("What is on my calendar today?")),
            BarAction(id: "drive", title: "Search Google Drive…", symbol: "externaldrive", words: "docs files find", run: .fill("search my drive for ")),
            BarAction(id: "gmail", title: "Open Gmail", symbol: "envelope.open", words: "google mail email", run: .perform(.openURL("https://mail.google.com"))),
            BarAction(id: "keep", title: "Open Google Keep", symbol: "lightbulb", words: "notes", run: .perform(.openURL("https://keep.google.com"))),
            BarAction(id: "gdrive", title: "Open Google Drive", symbol: "externaldrive", run: .perform(.openURL("https://drive.google.com"))),
            BarAction(id: "gcal", title: "Open Google Calendar", symbol: "calendar", run: .perform(.openURL("https://calendar.google.com"))),
            BarAction(id: "newdoc", title: "New Google Doc", symbol: "doc.badge.plus", words: "document", run: .perform(.openURL("https://docs.new"))),
            BarAction(id: "newsheet", title: "New Google Sheet", symbol: "tablecells.badge.ellipsis", words: "spreadsheet", run: .perform(.openURL("https://sheets.new"))),
            BarAction(id: "newslides", title: "New Google Slides", symbol: "rectangle.on.rectangle", words: "presentation deck", run: .perform(.openURL("https://slides.new"))),
        ]
        for pane in Assistant.settingsPanes.keys.sorted() {
            a.append(BarAction(id: "settings-" + pane, title: (pane == "wifi" ? "Wi-Fi" : pane.capitalized) + " Settings", symbol: "gearshape.2", words: "system preferences " + pane, run: .perform(.openSettings(pane))))
        }
        return a
    }()

    /// Actions whose title or extra words match every word typed (each as the start of a word), titles that start
    /// with what was typed first. Nothing typed: all of them, in their own order.
    static func search(_ query: String, in actions: [BarAction]) -> [BarAction] {
        let typed = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard !typed.isEmpty else { return actions }
        var first: [BarAction] = []
        var rest: [BarAction] = []
        for a in actions {
            let title = a.title.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            let all = title + a.words.lowercased().split(separator: " ").map(String.init)
            guard typed.allSatisfy({ t in all.contains { $0.hasPrefix(t) } }) else { continue }
            if typed.allSatisfy({ t in title.contains { $0.hasPrefix(t) } }) { first.append(a) } else { rest.append(a) }
        }
        return first + rest
    }

    /// Your shortcuts from the Shortcuts app, as actions.
    static func shortcuts(done: @escaping ([BarAction]) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            p.arguments = ["list"]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return DispatchQueue.main.async { done([]) } }
            let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let names = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            DispatchQueue.main.async { done(names.prefix(200).map { BarAction(id: "shortcut-" + $0, title: $0, symbol: "square.stack.3d.up", words: "shortcut", run: .shortcut($0)) }) }
        }
    }

    static func special(_ id: String) {
        switch id {
        case "playpause": NowPlaying.shared.playPause()
        case "dark": ClaudeTool.osascript("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode")
        case "awake": KeepAwake.shared.toggle()
        case "displaysleep": launch("/usr/bin/pmset", ["displaysleepnow"])
        case "screenshot": launch("/usr/bin/open", ["-b", "com.apple.screenshot.launcher"])
        case "allapps": Launcher.shared.open()
        case "plan": PlanWindow.shared.show()
        case "manager": SettingsWindow.shared.show(dock: nil)
        default: break
        }
    }

    static func launch(_ tool: String, _ arguments: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
    }
}

/// Files by name, through the Mac's own search index (the same one Spotlight uses), in your home folder.
final class FileSearch {
    private var process: Process?
    private var pending: DispatchWorkItem?
    private var token = 0

    /// Not the insides of apps, hidden folders, the Library or code dependencies.
    static func keep(_ path: String, home: String) -> Bool {
        guard path.hasPrefix(home + "/") else { return false }
        let inside = path.dropFirst(home.count)
        if inside.hasPrefix("/Library/") || inside.contains("/.") || inside.contains("/node_modules/") || inside.contains(".app/") { return false }
        return true
    }

    /// Names that start with what was typed, then a word in the name starting with it, then anywhere in the name;
    /// the most recently changed first within each.
    static func rank(_ paths: [String], query: String, limit: Int, modified: (String) -> Date = { ((try? FileManager.default.attributesOfItem(atPath: $0))?[.modificationDate] as? Date) ?? .distantPast }) -> [String] {
        let q = query.lowercased()
        var scored: [(rank: Int, date: Date, path: String)] = []
        for p in paths {
            let name = (p as NSString).lastPathComponent.lowercased()
            let rank = name.hasPrefix(q) ? 0 : name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains { $0.hasPrefix(q) } ? 1 : 2
            scored.append((rank, modified(p), p))
        }
        scored.sort { a, b in a.rank != b.rank ? a.rank < b.rank : a.date > b.date }
        return scored.prefix(limit).map { $0.path }
    }

    func search(_ query: String, done: @escaping ([String]) -> Void) {
        pending?.cancel()
        process?.terminate()
        process = nil
        token += 1
        let mine = token
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return done([]) }
        let work = DispatchWorkItem { [weak self] in
            let home = NSHomeDirectory()
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
            p.arguments = ["-onlyin", home, "-name", q]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            self?.process = p
            DispatchQueue.global(qos: .userInitiated).async {
                guard (try? p.run()) != nil else { return }
                // A very common word can match a great many files: stop looking after a moment.
                DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if p.isRunning { p.terminate() } }
                let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                let paths = text.split(separator: "\n").prefix(4000).map(String.init).filter { FileSearch.keep($0, home: home) }
                let best = FileSearch.rank(Array(paths.prefix(600)), query: q, limit: 30)
                DispatchQueue.main.async { if self?.token == mine { done(best) } }
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    /// What you changed most recently in Downloads, Desktop and Documents (shown before you type).
    static func recent(limit: Int = 25) -> [String] {
        let fm = FileManager.default
        var found: [(Date, String)] = []
        for dir in [FileManager.SearchPathDirectory.downloadsDirectory, .desktopDirectory, .documentDirectory] {
            guard let url = fm.urls(for: dir, in: .userDomainMask).first, let items = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else { continue }
            for item in items { found.append(((try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast, item.path)) }
        }
        return found.sorted { $0.0 > $1.0 }.prefix(limit).map { $0.1 }
    }
}

/// One row in the bar's list.
struct BarItem: Identifiable, Equatable {
    enum Kind: Equatable {
        case app(AppEntry)
        case file(String)
        case action(BarAction)
        case clip(String)
        case ask
        case local(Assistant.Reply)
        case sum(String)
        case research(String)
    }

    let id: String
    let section: String
    let title: String
    var detail = ""
    /// An SF Symbol, or nil to show the icon of the file at `path`.
    var symbol: String?
    var path: String?
    /// What Return does, shown on the selected row.
    var hint = "Open"
    let kind: Kind
}

final class BarModel: ObservableObject {
    static let shared = BarModel()

    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            selection = 0
            refreshFiles()
        }
    }
    @Published var mode = BarMode.all {
        didSet {
            guard mode != oldValue else { return }
            selection = 0
            if mode == .files { recent = FileSearch.recent() }
            refreshFiles()
        }
    }
    @Published var selection = 0
    @Published private(set) var apps: [AppEntry] = []
    @Published private(set) var shortcuts: [BarAction] = []
    @Published private(set) var files: [String] = []
    @Published private(set) var recent: [String] = []
    /// The conversation with Claude: each thing asked and what it answered, oldest first.
    @Published private(set) var thread: [Assistant.Turn] = []
    @Published private(set) var asking = false
    /// What is being asked right now, and what Claude is doing about it.
    @Published private(set) var pending = ""
    @Published private(set) var status = ""
    @Published private(set) var failed = false
    /// How each thing done for the last answer went.
    @Published private(set) var outcomes: [String] = []
    /// What is in front of you, when the bar was opened to ask about it (Shift-Command-Space).
    @Published var context: ScreenContext?
    /// Shown when it was opened that way and there was nothing to read.
    @Published private(set) var contextNote = ""
    /// Changes each time the bar opens, so the field takes the typing again.
    @Published private(set) var session = 0

    private let search = FileSearch()
    private var icons: [String: NSImage] = [:]
    private var askToken = 0
    private var lastActive = Date.distantPast
    private(set) var history: [String] = []
    private var historyAt = -1

    var conversation: Bool { asking || failed || !thread.isEmpty }

    var items: [BarItem] {
        BarModel.compose(query: query, mode: mode, apps: apps, mostUsed: Usage.mostUsed(Usage.shared.counts, excluding: [], limit: 12), actions: BarActions.builtIn + shortcuts, files: files, recent: recent, clips: ClipboardHistory.shared.items, canAsk: Assistant.available)
    }

    /// What the bar lists for what is typed. In a mode, only that kind. Otherwise: a sum's answer, a command the bar
    /// knows, the best few apps, actions and files, and a row that asks Claude. Asking comes first when what was
    /// typed reads as a question or a request (so Return asks), last when it reads as a name.
    static func compose(query: String, mode: BarMode, apps: [AppEntry], mostUsed: [String], actions: [BarAction], files: [String], recent: [String], clips: [String], canAsk: Bool) -> [BarItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        func app(_ a: AppEntry, _ section: String) -> BarItem { BarItem(id: "app:" + a.path, section: section, title: a.name, detail: a.kind == "Other" ? "App" : a.kind, path: a.path, kind: .app(a)) }
        func file(_ p: String, _ section: String) -> BarItem {
            BarItem(id: "file:" + p, section: section, title: (p as NSString).lastPathComponent, detail: (((p as NSString).deletingLastPathComponent) as NSString).abbreviatingWithTildeInPath, path: p, kind: .file(p))
        }
        func action(_ a: BarAction, _ section: String) -> BarItem {
            var hint = "Run"
            if case .fill = a.run { hint = "Fill in" }
            if case .ask = a.run { hint = "Ask Claude" }
            var detail = ""
            if case .shortcut = a.run { detail = "Shortcut" }
            return BarItem(id: "action:" + a.id, section: section, title: a.title, detail: detail, symbol: a.symbol, hint: hint, kind: .action(a))
        }

        switch mode {
        case .apps:
            if q.isEmpty {
                let top = mostUsed.compactMap { p in apps.first { $0.path == p } }
                return top.map { app($0, "Most used") } + apps.filter { a in !top.contains(a) }.map { app($0, "All apps") }
            }
            return AppCatalog.search(q, in: apps).prefix(60).map { app($0, "Apps") }
        case .files:
            return q.count < 2 ? recent.map { file($0, "Recent") } : files.map { file($0, "Files") }
        case .actions:
            return BarActions.search(q, in: actions).prefix(80).map { action($0, "Actions") }
        case .clipboard:
            let found = q.isEmpty ? clips : clips.filter { $0.localizedCaseInsensitiveContains(q) }
            return found.enumerated().map { i, s in
                let line = s.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").first.map(String.init) ?? s
                return BarItem(id: "clip:\(i)", section: "Clipboard", title: String(line.prefix(120)), detail: s.count > line.count ? "\(s.count) characters" : "", symbol: "doc.on.clipboard", hint: "Paste", kind: .clip(s))
            }
        case .all:
            guard !q.isEmpty else { return [] }
            if let sum = Sum.answer(q) { return [BarItem(id: "sum", section: "Answer", title: "= " + sum, symbol: "equal", hint: "Copy", kind: .sum(sum))] }
            let appHits = AppCatalog.search(q, in: apps).prefix(4).map { app($0, "Apps") }
            let actionHits = q.count >= 2 ? BarActions.search(q, in: actions).prefix(3).map { action($0, "Actions") } : []
            let fileHits = files.prefix(5).map { file($0, "Files") }
            let found = Array(appHits) + Array(actionHits) + Array(fileHits)
            if canAsk, let request = LauncherModel.researchRequest(q) {
                return [BarItem(id: "research", section: "Claude", title: "Research: " + request, detail: "Works in the background in your research folder", symbol: "sparkles", hint: "Start", kind: .research(request))] + found
            }
            if let local = LocalCommands.parse(q, apps: apps.map(\.name)) {
                return [BarItem(id: "local", section: "Command", title: local.say, symbol: "bolt", hint: "Do it", kind: .local(local))] + found
            }
            guard canAsk else { return found }
            let ask = BarItem(id: "ask", section: "Claude", title: "Ask Claude: " + q, symbol: "sparkle", hint: "Ask", kind: .ask)
            return LauncherModel.isQuestion(q, matches: appHits.count + actionHits.count) ? [ask] + found : found + [ask]
        }
    }

    func icon(_ path: String) -> NSImage {
        if let i = icons[path] { return i }
        let i = NSWorkspace.shared.icon(forFile: path)
        icons[path] = i
        return i
    }

    /// The bar is opening: a conversation from the last minute is kept, anything older starts again.
    func opened(mode: BarMode = .all, context: ScreenContext? = nil, note: String = "") {
        apps = AppCatalog.scan()
        BarActions.shortcuts { [weak self] in self?.shortcuts = $0 }
        // Something new to ask about starts a new conversation.
        if context != nil || (!asking && Date().timeIntervalSince(lastActive) > 60) { endConversation() }
        self.context = context
        contextNote = note
        query = ""
        self.mode = mode
        selection = 0
        historyAt = -1
        session += 1
    }

    private func refreshFiles() {
        guard mode == .files || mode == .all else { return }
        search.search(query) { [weak self] found in
            guard let self else { return }
            self.files = found
            self.selection = min(self.selection, max(0, self.items.count - 1))
        }
    }

    func move(_ delta: Int) {
        let n = items.count
        guard n > 0 else { return }
        selection = min(n - 1, max(0, selection + delta))
    }

    /// Up Arrow in an empty field brings back what you asked before.
    func recall(_ delta: Int) {
        guard !history.isEmpty else { return }
        historyAt = min(history.count - 1, max(-1, historyAt + delta))
        query = historyAt < 0 ? "" : history[historyAt]
    }

    func endConversation() {
        askToken += 1
        asking = false
        failed = false
        thread = []
        outcomes = []
        pending = ""
    }

    private func answered(_ question: String, _ answer: String) {
        thread = Array((thread + [Assistant.Turn(asked: question, answered: answer)]).suffix(8))
        lastActive = Date()
    }

    private func perform(_ actions: [Assistant.Action]) {
        for a in actions { Assistant.perform(a, apps: apps) { [weak self] line in self?.outcomes.append(line) } }
    }

    /// Ask Claude what is typed (or `text`). Commands the bar knows are done at once; "research …" starts a
    /// background job; mail, calendar and Drive questions go to your Google account; everything else gets a quick
    /// answer, with whatever it asked Ledge to do carried out.
    func ask(_ text: String? = nil) {
        let question = (text ?? query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !asking else { return }
        history = Array(([question] + history.filter { $0 != question }).prefix(20))
        historyAt = -1
        query = ""
        failed = false
        outcomes = []
        lastActive = Date()
        let about = context
        if about == nil, let local = LocalCommands.parse(question, apps: apps.map(\.name)) {
            answered(question, local.say)
            perform(local.actions)
            return
        }
        guard Assistant.available else {
            failed = true
            return
        }
        if about == nil, Brief.matches(question) { return brief() }
        if about == nil, let request = LauncherModel.researchRequest(question) {
            let folders = Store.shared.config.researchFolders.filter { FileManager.default.fileExists(atPath: $0) }
            if let folder = folders.first {
                Research.shared.start(request, folder: folder)
                answered(question, "Research started in \(URL(fileURLWithPath: folder).lastPathComponent). It runs in the background; the answer will be on the Research tile in the dock and in Documents, Ledge Research.")
            } else {
                answered(question, "Add a research folder in the Dock Manager (General) first.")
            }
            return
        }
        askToken += 1
        let mine = askToken
        let earlier = thread
        asking = true
        pending = question
        func google(_ task: String) {
            status = "Looking in your mail and calendar…"
            Google.run(task, history: earlier) { [weak self] answer in
                guard let self, self.askToken == mine else { return }
                self.asking = false
                if let answer, !answer.isEmpty { self.answered(question, answer) } else { self.failed = true }
            }
        }
        if about == nil, Google.looksLike(question) { return google(question) }
        status = about == nil ? "Thinking…" : "Reading \(about!.what)…"
        Assistant.ask(question, apps: apps, history: earlier, context: about) { [weak self] reply in
            guard let self, self.askToken == mine else { return }
            guard let reply else {
                self.asking = false
                self.failed = true
                return
            }
            for case .google(let task) in reply.actions { return google(task) }
            self.asking = false
            self.answered(question, reply.say)
            self.perform(reply.actions)
        }
    }

    /// The morning brief: what Ledge knows by itself first, then today's calendar and the mail that needs you.
    func brief() {
        guard !asking else { return }
        askToken += 1
        let mine = askToken
        asking = true
        failed = false
        outcomes = []
        pending = "Morning brief"
        status = "Putting your day together…"
        let local = Brief.localNow()
        Google.run(Brief.task, lines: 18) { [weak self] answer in
            guard let self, self.askToken == mine else { return }
            self.asking = false
            let google = answer.flatMap { $0.isEmpty ? nil : $0 } ?? "Your Google account did not answer, so the calendar and mail are missing. Try again in a moment."
            self.answered("Morning brief", (local + [google]).joined(separator: "\n\n"))
        }
    }

    /// Do what a row is for. Returns true when the bar should close afterwards.
    func activate(_ item: BarItem, reveal: Bool = false) -> Bool {
        switch item.kind {
        case .app(let a):
            if reveal { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: a.path)]) } else { openApp(a.path) }
            return true
        case .file(let p):
            if reveal { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) } else { NSWorkspace.shared.open(URL(fileURLWithPath: p)) }
            return true
        case .action(let a):
            switch a.run {
            case .perform(let act):
                Assistant.perform(act, apps: apps)
                return true
            case .fill(let start):
                mode = .all
                query = start
                return false
            case .ask(let text):
                mode = .all
                ask(text)
                return false
            case .shortcut(let name):
                BarActions.launch("/usr/bin/shortcuts", ["run", name])
                return true
            case .special(let id):
                BarActions.special(id)
                return true
            }
        case .clip(let s):
            ClipboardHistory.shared.copy(s)
            Bar.pasteSoon()
            return true
        case .sum(let s):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(s, forType: .string)
            return true
        case .ask, .local, .research:
            ask()
            return false
        }
    }

    /// For a picture of the bar without the keyboard (checks only).
    func stage(query: String, mode: BarMode, thread: [Assistant.Turn] = [], outcomes: [String] = []) {
        apps = AppCatalog.scan()
        self.mode = mode
        if mode == .files { recent = FileSearch.recent() }
        self.query = query
        self.thread = thread
        self.outcomes = outcomes
    }
}

final class BarPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    // The bar's keys are taken here, in the panel itself, so they work whichever app is in front. Command keys
    // arrive as key equivalents; saying "handled" is what stops the Mac's "nothing took that key" sound.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, Bar.shared.key(event) == nil { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, !event.modifierFlags.contains(.command), Bar.shared.key(event) == nil { return }
        super.sendEvent(event)
    }
}

final class Bar: NSObject, NSWindowDelegate {
    static let shared = Bar()
    static let width: CGFloat = 680
    static let height: CGFloat = 640
    /// Clear space around the glass inside the panel, so the glass's own soft edge is never cut by the window.
    static let inset: CGFloat = 28
    private static let placeKey = "barTopLeft"

    private var panel: BarPanel?
    private var closing = false
    private let model = BarModel.shared

    var isOpen: Bool { panel?.isVisible ?? false }

    func toggle() { isOpen ? close() : open() }

    /// Where the bar's top-left corner goes: where you last dragged it if that is still on a screen, otherwise
    /// centred, a quarter of the way down the main screen.
    static func topLeft(saved: [Double]?, screens: [NSRect], main: NSRect) -> NSPoint {
        if let s = saved, s.count == 2 {
            let p = NSPoint(x: s[0], y: s[1])
            let bar = NSRect(x: p.x, y: p.y - 60, width: width, height: 60)
            if screens.contains(where: { $0.intersection(bar).width > 200 && $0.intersection(bar).height > 30 }) { return p }
        }
        return NSPoint(x: main.midX - width / 2, y: main.maxY - main.height * 0.24)
    }

    /// Shift-Command-Space: read what is in front first (while that app still has the keyboard), then open the
    /// bar to ask about it.
    func openAbout() {
        if isOpen { return close() }
        ScreenReader.capture { [weak self] context in
            let note = context != nil ? "" : AXIsProcessTrusted() ? "Nothing to read in front. Select some text first, then press Shift-Command-Space." : "Ledge needs the Accessibility permission to read what is in front (System Settings, Privacy & Security, Accessibility)."
            self?.open(context: context, note: note)
        }
    }

    func open(mode: BarMode = .all, context: ScreenContext? = nil, note: String = "") {
        guard let screen = NSScreen.main else { return }
        Launcher.shared.close()
        if panel == nil {
            let p = BarPanel(contentRect: NSRect(x: 0, y: 0, width: Bar.width + 2 * Bar.inset, height: Bar.height + 2 * Bar.inset), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.level = .modalPanel
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            p.isMovableByWindowBackground = true
            p.hidesOnDeactivate = false
            p.delegate = self
            p.contentView = NSHostingView(rootView: BarView(close: { [weak self] in self?.close() }).environmentObject(Store.shared))
            panel = p
        }
        model.opened(mode: mode, context: context, note: note)
        let at = Bar.topLeft(saved: UserDefaults.standard.array(forKey: Bar.placeKey) as? [Double], screens: NSScreen.screens.map(\.frame), main: screen.frame)
        closing = true  // placing it is not you dragging it
        panel?.setFrameTopLeftPoint(NSPoint(x: at.x - Bar.inset, y: at.y + Bar.inset))
        closing = false
        panel?.alphaValue = 0
        // Not activating Ledge: the app you were in stays in front, so a pasted clipping lands in it.
        panel?.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel?.animator().alphaValue = 1 }
    }

    func close() {
        guard let panel, panel.isVisible, !closing else { return }
        closing = true
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.1; panel.animator().alphaValue = 0 }, completionHandler: { [weak self] in
            panel.orderOut(nil)
            self?.closing = false
        })
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    func windowDidMove(_ notification: Notification) {
        guard let f = panel?.frame, !closing, isOpen else { return }
        UserDefaults.standard.set([Double(f.minX + Bar.inset), Double(f.maxY - Bar.inset)], forKey: Bar.placeKey)
    }

    /// Which of Command-1 to Command-4 a key is (nil for any other key).
    static func digit(_ keyCode: Int) -> Int? {
        [kVK_ANSI_1: 1, kVK_ANSI_2: 2, kVK_ANSI_3: 3, kVK_ANSI_4: 4][keyCode]
    }

    /// nil when the bar used the key; the event itself when it is ordinary typing.
    func key(_ e: NSEvent) -> NSEvent? {
        guard isOpen else { return e }
        let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let code = Int(e.keyCode)
        if flags.contains(.command), let n = Bar.digit(code), let m = BarMode.forDigit(n) {
            if model.conversation { model.endConversation() }
            model.mode = model.mode == m ? .all : m
            return nil
        }
        switch code {
        case kVK_Escape:
            if !model.query.isEmpty { model.query = "" }
            else if model.conversation { model.endConversation() }
            else if model.mode != .all { model.mode = .all }
            else { close() }
            return nil
        case kVK_DownArrow:
            if model.conversation { return e }
            if model.items.isEmpty { model.recall(-1) } else { model.move(1) }
            return nil
        case kVK_UpArrow:
            if model.conversation { model.recall(1); return nil }
            if model.items.isEmpty || (model.selection == 0 && model.mode == .all && model.query.isEmpty) { model.recall(1) } else { model.move(-1) }
            return nil
        case kVK_Delete:
            // Backspace in an empty field leaves the mode, as removing Spotlight's token does.
            if model.query.isEmpty, model.mode != .all, !model.conversation {
                model.mode = .all
                return nil
            }
            return e
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if flags.contains(.shift) || model.conversation {
                model.ask()
                return nil
            }
            let items = model.items
            if items.indices.contains(model.selection) {
                if model.activate(items[model.selection], reveal: flags.contains(.command)) { close() }
            } else if !model.query.isEmpty {
                model.ask()
            }
            return nil
        default: return e
        }
    }

    /// Press Command-V in the app in front, once the bar has gone (needs the Accessibility permission Ledge
    /// already uses; without it the clipping is just left on the clipboard).
    static func pasteSoon() {
        guard AXIsProcessTrusted() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            let source = CGEventSource(stateID: .combinedSessionState)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
                e?.flags = .maskCommand
                e?.post(tap: .cghidEventTap)
            }
        }
    }

    /// Save a picture of the bar as a PNG (LEDGE_BAR_SHOT=<file>, with LEDGE_BAR_QUERY and LEDGE_BAR_MODE), without
    /// needing it on screen.
    func save(to path: String, query: String, mode: BarMode, answer: String?) {
        model.stage(query: answer == nil ? query : "", mode: mode, thread: answer.map { [Assistant.Turn(asked: query, answered: $0)] } ?? [], outcomes: answer == nil ? [] : ["Added to your calendar: Physics study group, 12 Dec 2026 at 4:00 PM"])
        let host = NSHostingView(rootView: BarView(close: {}).environmentObject(Store.shared).padding(30).background(LinearGradient(colors: [Color(red: 0.2, green: 0.3, blue: 0.5), Color(red: 0.55, green: 0.35, blue: 0.4)], startPoint: .topLeading, endPoint: .bottomTrailing)))
        let size = NSSize(width: Bar.width + 60, height: Bar.height + 60)
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        w.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            _ = w
        }
    }
}

struct BarView: View {
    var close: () -> Void
    @ObservedObject var model = BarModel.shared
    @ObservedObject var clips = ClipboardHistory.shared
    @FocusState private var typing: Bool

    private static let claude = Color(red: 0.85, green: 0.47, blue: 0.34)

    var body: some View {
        let items = model.items
        VStack(spacing: 10) {
            field
            if let c = model.context { about(c) } else if !model.contextNote.isEmpty && !model.conversation && model.query.isEmpty {
                Text(model.contextNote).font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(14).modifier(Glassy(radius: 18))
            }
            if model.conversation {
                answer
            } else if !items.isEmpty {
                list(items)
            } else if model.mode != .all {
                Text(empty).font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(16).modifier(Glassy(radius: 20))
            }
            Spacer(minLength: 0)
        }
        .frame(width: Bar.width, height: Bar.height, alignment: .top)
        .padding(Bar.inset)
        .onAppear { typing = true }
        .onChange(of: model.session) { _, _ in typing = true }
    }

    /// What the question will be about, with the usual things to ask one click away.
    private func about(_ c: ScreenContext) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "text.viewfinder").foregroundStyle(BarView.claude)
            Text(c.label).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            if !model.asking {
                ForEach(["Summarize", "Explain", "Key points"], id: \.self) { ask in
                    Button(ask) { model.ask(ask == "Key points" ? "Give me the key points" : ask + " this") }
                        .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).padding(.horizontal, 10).padding(.vertical, 4).background(Color.primary.opacity(0.1), in: Capsule())
                }
            }
            Button { model.context = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).help("Ask without it")
        }
        .padding(.horizontal, 14).frame(height: 40)
        .modifier(Glassy(radius: 20))
    }

    private var empty: String {
        switch model.mode {
        case .files: return model.query.count < 2 ? "Nothing recent in Downloads, Desktop or Documents." : "No file with that in its name."
        case .clipboard: return clips.items.isEmpty ? "Nothing copied yet. What you copy while Ledge runs is kept here (never passwords from a password manager)." : "Nothing you copied matches."
        default: return "Nothing found."
        }
    }

    private var field: some View {
        HStack(spacing: 10) {
            if model.mode == .all {
                Image(systemName: "sparkle").font(.system(size: 19, weight: .medium)).foregroundStyle(BarView.claude).frame(width: 26)
            } else {
                Label(model.mode.name, systemImage: model.mode.symbol).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color.primary.opacity(0.12), in: Capsule())
            }
            TextField(model.conversation ? "Ask a follow-up" : model.context != nil ? "Ask about this" : model.mode.placeholder, text: $model.query).textFieldStyle(.plain).font(.system(size: 21)).focused($typing)
            if model.asking {
                ProgressView().controlSize(.small)
            } else if !model.query.isEmpty && Assistant.available && (model.mode == .all || model.conversation) {
                Button { model.ask() } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 24)).foregroundStyle(BarView.claude) }
                    .buttonStyle(.plain).help("Ask Claude (Shift-Return)")
            } else {
                HStack(spacing: 6) {
                    ForEach(Array(BarMode.allCases.dropFirst()), id: \.rawValue) { m in
                        Button {
                            if model.conversation { model.endConversation() }
                            model.mode = model.mode == m ? .all : m
                        } label: {
                            Image(systemName: m.symbol).font(.system(size: 13, weight: .medium)).frame(width: 30, height: 30)
                                .background(Color.primary.opacity(model.mode == m ? 0.2 : 0.08), in: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain).help("\(m.name) (Command-\(m.rawValue))")
                    }
                }
            }
        }
        .padding(.horizontal, 18).frame(height: 58)
        .modifier(Glassy(radius: 29))
    }

    private func list(_ items: [BarItem]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                        if i == 0 || items[i - 1].section != item.section {
                            Text(item.section).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 10).padding(.top, i == 0 ? 2 : 8).padding(.bottom, 2)
                        }
                        row(item, selected: i == model.selection)
                            .id(item.id)
                            .onTapGesture {
                                model.selection = i
                                if model.activate(item, reveal: NSEvent.modifierFlags.contains(.command)) { close() }
                            }
                    }
                }
                .padding(8)
            }
            .frame(maxHeight: 470)
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: model.selection) { _, i in if items.indices.contains(i) { proxy.scrollTo(items[i].id) } }
        }
        .modifier(Glassy(radius: 22))
    }

    private func row(_ item: BarItem, selected: Bool) -> some View {
        HStack(spacing: 10) {
            if let symbol = item.symbol {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(symbol.hasPrefix("sparkle") ? BarView.claude : Color.primary.opacity(0.8))
                    .frame(width: 28, height: 28).background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            } else if let path = item.path {
                Image(nsImage: model.icon(path)).resizable().frame(width: 28, height: 28)
            }
            Text(item.title).font(.system(size: 14)).lineLimit(1).truncationMode(.middle)
            if !item.detail.isEmpty { Text(item.detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head) }
            Spacer(minLength: 0)
            if selected { Text(item.hint + "  \u{21A9}").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 8).frame(height: 40)
        .background(Color.primary.opacity(selected ? 0.13 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
    }

    private func words(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }

    private var answer: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(model.thread.suffix(4).enumerated()), id: \.offset) { _, turn in
                        Text(turn.asked).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Text(words(turn.answered)).font(.system(size: 15)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Array(model.outcomes.enumerated()), id: \.offset) { _, line in
                        Label(line, systemImage: line.hasPrefix("Could not") || line.hasPrefix("No contact") ? "exclamationmark.triangle" : "checkmark.circle").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if model.asking {
                        Text(model.pending).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Text(model.status).font(.system(size: 15)).foregroundStyle(.secondary)
                    }
                    if model.failed {
                        Text(Assistant.available ? "Claude did not answer. Check that the claude tool is signed in (run claude in Terminal), then try again." : "The claude tool is not installed on this Mac, so there is nobody to ask.").font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
            .frame(maxHeight: 400)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Image(systemName: "sparkle").foregroundStyle(BarView.claude)
                Text("Claude").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if let last = model.thread.last {
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(last.answered, forType: .string)
                    }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                }
                Text("Esc ends").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
        }
        .padding(16)
        .modifier(Glassy(radius: 22))
    }
}
