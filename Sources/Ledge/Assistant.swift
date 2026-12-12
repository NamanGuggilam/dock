import AppKit
import SwiftUI

/// Claude in the launcher's bar: ask something in plain words and it answers, and can do things on the Mac for you
/// (open an app, a website or a settings pane, search the web or your files, set the volume, switch dark mode,
/// start Zen, copy text). It uses the `claude` command-line tool on this Mac with your own account. What you type,
/// and the names of your installed apps, are what is sent.
///
/// Claude never runs commands itself: it replies with a short answer and a list of actions from the fixed set below,
/// and Ledge carries those out. Anything else in a reply is ignored.
enum Assistant {
    enum Action: Equatable {
        case openApp(String)
        case openURL(String)
        case webSearch(String)
        case findFiles(String)
        case openSettings(String)
        case volume(Int)
        case darkMode(Bool)
        case zen(task: String)
        case zenOff
        case copy(String)
    }

    struct Reply: Equatable {
        var say: String
        var actions: [Action]
    }

    static var available: Bool { ZenAdvisor.tool != nil }

    static func prompt(_ question: String, apps: [String]) -> String {
        """
        You are the assistant in a Mac launcher's search bar, in the role Siri plays. The person typed: "\(question.prefix(500))"

        Reply with ONLY one JSON object and no other text: {"say": "<a short, direct answer or confirmation, plain text, at most 3 sentences>", "actions": [ ... ]}
        "actions" may be empty (for a plain question) or hold any of these, in the order to do them:
        {"type":"open_app","name":"<one of the installed apps below, exact name>"}
        {"type":"open_url","url":"https://..."}
        {"type":"web_search","query":"..."}
        {"type":"find_files","query":"<part of a file name>"}
        {"type":"open_settings","pane":"<wifi|bluetooth|network|sound|displays|battery|keyboard|trackpad|accessibility|notifications|focus|appearance|wallpaper|privacy|general|storage|software update>"}
        {"type":"volume","level":<0-100>}
        {"type":"dark_mode","on":<true|false>}
        {"type":"zen","task":"<what they want to focus on, or empty>"}
        {"type":"zen_off"}
        {"type":"copy","text":"<text to put on the clipboard>"}
        Only use an action when the person asked for something to be done. If they asked a question, answer it in "say". If you cannot do what they asked with these actions, say so briefly.
        Installed apps: \(apps.prefix(150).joined(separator: ", "))
        """
    }

    /// The first JSON object in the reply, with only the actions Ledge knows and sane values.
    static func parse(_ text: String, apps: [String]) -> Reply? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let obj = try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8)) as? [String: Any] else { return nil }
        let say = (obj["say"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var actions: [Action] = []
        for a in obj["actions"] as? [[String: Any]] ?? [] {
            let s = { (k: String) in (a[k] as? String ?? "").trimmingCharacters(in: .whitespaces) }
            switch a["type"] as? String {
            case "open_app":
                // Only an app that is really installed (matched without regard to case).
                if let name = apps.first(where: { $0.caseInsensitiveCompare(s("name")) == .orderedSame }) { actions.append(.openApp(name)) }
            case "open_url":
                if let u = URL(string: s("url")), ["https", "http"].contains(u.scheme?.lowercased() ?? ""), u.host != nil { actions.append(.openURL(s("url"))) }
            case "web_search": if !s("query").isEmpty { actions.append(.webSearch(s("query"))) }
            case "find_files": if !s("query").isEmpty { actions.append(.findFiles(s("query"))) }
            case "open_settings": if settingsPanes[s("pane").lowercased()] != nil { actions.append(.openSettings(s("pane").lowercased())) }
            case "volume": if let n = a["level"] as? Int ?? (a["level"] as? Double).map({ Int($0) }) { actions.append(.volume(min(100, max(0, n)))) }
            case "dark_mode": if let on = a["on"] as? Bool { actions.append(.darkMode(on)) }
            case "zen": actions.append(.zen(task: String(s("task").prefix(100))))
            case "zen_off": actions.append(.zenOff)
            case "copy": if !s("text").isEmpty { actions.append(.copy(String(s("text").prefix(5000)))) }
            default: break
            }
        }
        guard !say.isEmpty || !actions.isEmpty else { return nil }
        return Reply(say: say.isEmpty ? "Done." : say, actions: Array(actions.prefix(6)))
    }

    /// System Settings panes by the plain names Claude is given.
    static let settingsPanes: [String: String] = [
        "wifi": "com.apple.wifi-settings-extension", "bluetooth": "com.apple.BluetoothSettings", "network": "com.apple.Network-Settings.extension",
        "sound": "com.apple.Sound-Settings.extension", "displays": "com.apple.Displays-Settings.extension", "battery": "com.apple.Battery-Settings.extension",
        "keyboard": "com.apple.Keyboard-Settings.extension", "trackpad": "com.apple.Trackpad-Settings.extension", "accessibility": "com.apple.Accessibility-Settings.extension",
        "notifications": "com.apple.Notifications-Settings.extension", "focus": "com.apple.Focus-Settings.extension", "appearance": "com.apple.Appearance-Settings.extension",
        "wallpaper": "com.apple.Wallpaper-Settings.extension", "privacy": "com.apple.settings.PrivacySecurity.extension", "general": "com.apple.systempreferences.GeneralSettings",
        "storage": "com.apple.settings.Storage", "software update": "com.apple.Software-Update-Settings.extension",
    ]

    static func ask(_ question: String, apps: [AppEntry], done: @escaping (Reply?) -> Void) {
        let names = apps.map(\.name)
        // The quickest model: this is a command bar, it should answer in a moment.
        ClaudeTool.run(prompt(question, apps: names), model: "haiku", timeout: 60) { text in done(text.flatMap { parse($0, apps: names) }) }
    }

    /// Carry out one action.
    static func perform(_ action: Action, apps: [AppEntry]) {
        switch action {
        case .openApp(let name): if let app = apps.first(where: { $0.name == name }) { openApp(app.path) }
        case .openURL(let url): if let u = URL(string: url) { NSWorkspace.shared.open(u) }
        case .webSearch(let q):
            var c = URLComponents(string: "https://duckduckgo.com/")!
            c.queryItems = [URLQueryItem(name: "q", value: q)]
            if let u = c.url { NSWorkspace.shared.open(u) }
        case .findFiles(let q):
            // Finder's own search window for that name.
            let script = "tell application \"Finder\" to activate"
            _ = script
            NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory()))
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(q, forType: .string)
        case .openSettings(let pane):
            if let id = settingsPanes[pane], let u = URL(string: "x-apple.systempreferences:\(id)") { NSWorkspace.shared.open(u) }
        case .volume(let n): ClaudeTool.osascript("set volume output volume \(n)")
        case .darkMode(let on): ClaudeTool.osascript("tell application \"System Events\" to tell appearance preferences to set dark mode to \(on)")
        case .zen(let task): if !Zen.shared.on { Zen.shared.start(task: task, music: false, ask: Store.shared.config.zenAsk) }
        case .zenOff: if Zen.shared.on { Zen.shared.stop() }
        case .copy(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }

    /// What an action does, in a few words (shown under the answer).
    static func label(_ a: Action) -> String {
        switch a {
        case .openApp(let n): return "Opened \(n)"
        case .openURL(let u): return "Opened \(URL(string: u)?.host ?? u)"
        case .webSearch(let q): return "Searched the web for \u{201C}\(q)\u{201D}"
        case .findFiles(let q): return "Opened your home folder; \u{201C}\(q)\u{201D} is on the clipboard to search for"
        case .openSettings(let p): return "Opened \(p.capitalized) settings"
        case .volume(let n): return "Volume set to \(n)%"
        case .darkMode(let on): return on ? "Dark mode on" : "Dark mode off"
        case .zen(let t): return t.isEmpty ? "Zen started" : "Zen started: \(t)"
        case .zenOff: return "Zen ended"
        case .copy: return "Copied to the clipboard"
        }
    }
}

/// Running the `claude` command-line tool (signed in with your own account) and small system scripts.
enum ClaudeTool {
    /// Run Claude once and hand back what it printed. `model`: a model alias ("haiku" for quick answers; nil for
    /// the tool's default). `folder`: where it runs (its notes and memory for that folder apply). `tools`: the tools
    /// it may use without asking (none by default, so it can only answer). Returns the running process so it can
    /// be stopped.
    @discardableResult
    static func run(_ prompt: String, model: String? = nil, folder: URL? = nil, tools: [String] = [], timeout: TimeInterval, done: @escaping (String?) -> Void) -> Process? {
        guard let tool = ZenAdvisor.tool else {
            done(nil)
            return nil
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments(prompt: prompt, model: model, tools: tools)
        p.currentDirectoryURL = folder ?? FileManager.default.temporaryDirectory
        // Use the account the tool is signed in with, not a key that happens to be in the environment.
        var env = ProcessInfo.processInfo.environment
        for key in env.keys where key.hasPrefix("ANTHROPIC_") || key.hasPrefix("CLAUDE") { env[key] = nil }
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        DispatchQueue.global(qos: .userInitiated).async {
            guard (try? p.run()) != nil else { return DispatchQueue.main.async { done(nil) } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let text = String(data: data, encoding: .utf8)
            DispatchQueue.main.async { done(text?.isEmpty == false ? text : nil) }
        }
        return p
    }

    static func arguments(prompt: String, model: String?, tools: [String]) -> [String] {
        var a = ["-p", prompt]
        if let model { a += ["--model", model] }
        if !tools.isEmpty { a += ["--allowedTools", tools.joined(separator: ",")] }
        return a
    }

    static func osascript(_ source: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", source]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
        }
    }
}

/// Commands the bar understands by itself, with no round trip to Claude, so the obvious ones are instant:
/// "open notes", "volume 30", "mute", "dark mode on", "zen", "zen off", "settings wifi", "search kerr metric".
/// Anything it does not recognise for certain goes to Claude.
enum LocalCommands {
    static func parse(_ query: String, apps: [String]) -> Assistant.Reply? {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let words = q.split(separator: " ").map(String.init)
        guard let first = words.first else { return nil }
        let rest = words.dropFirst().joined(separator: " ")
        func reply(_ say: String, _ a: Assistant.Action) -> Assistant.Reply { Assistant.Reply(say: say, actions: [a]) }

        switch first {
        case "open", "launch", "start":
            // Only when the rest is exactly one installed app (otherwise it may mean something else).
            if let app = apps.first(where: { $0.lowercased() == rest }) { return reply("Opening \(app).", .openApp(app)) }
            if rest.hasSuffix(" settings"), let pane = pane(String(rest.dropLast(9))) { return reply("Opening \(pane.capitalized) settings.", .openSettings(pane)) }
        case "settings":
            if let pane = pane(rest) { return reply("Opening \(pane.capitalized) settings.", .openSettings(pane)) }
        case "volume":
            if let n = Int(rest.replacingOccurrences(of: "%", with: "")), (0...100).contains(n) { return reply("Volume \(n)%.", .volume(n)) }
        case "mute": if rest.isEmpty { return reply("Muted.", .volume(0)) }
        case "dark", "light":
            if rest == "mode" || rest == "mode on" { return reply(first == "dark" ? "Dark mode on." : "Light mode on.", .darkMode(first == "dark")) }
            if rest == "mode off" { return reply(first == "dark" ? "Dark mode off." : "Dark mode on.", .darkMode(first != "dark")) }
        case "zen":
            if rest == "off" || rest == "stop" || rest == "end" { return reply("Zen ended.", .zenOff) }
            if rest.isEmpty || rest == "on" { return reply("Zen started.", .zen(task: "")) }
            return reply("Zen started: \(rest).", .zen(task: String(query.trimmingCharacters(in: .whitespaces).dropFirst(4))))
        case "search", "google":
            if !rest.isEmpty { return reply("Searching the web.", .webSearch(String(query.trimmingCharacters(in: .whitespaces).dropFirst(first.count + 1)))) }
        default: break
        }
        return nil
    }

    private static func pane(_ name: String) -> String? {
        let n = name.replacingOccurrences(of: "wi-fi", with: "wifi").trimmingCharacters(in: .whitespaces)
        return Assistant.settingsPanes[n] != nil ? n : nil
    }
}

/// Research mode: a longer piece of work for Claude, run in the background in one of your research folders (so that
/// folder's notes and Claude's memory of it apply). It may read the folder and search the web; it cannot change
/// files or run commands. The answer is saved as a Markdown file and listed on the Research tile.
final class Research: ObservableObject {
    static let shared = Research()

    struct Job: Identifiable, Equatable {
        let id: UUID
        let question: String
        let folder: String
        let started: Date
        var finished: Date?
        /// Where the answer was saved; nil while running or if it failed.
        var file: String?
        var failed = false
        var running: Bool { finished == nil }
    }

    @Published private(set) var jobs: [Job] = []
    private var processes: [UUID: Process] = [:]
    static let tools = ["Read", "Grep", "Glob", "WebSearch", "WebFetch"]
    static let outputFolder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Ledge Research")

    var running: Int { jobs.filter(\.running).count }
    /// Finished since you last looked at the list.
    @Published var unseen = 0

    static func prompt(_ question: String) -> String {
        """
        \(question)

        Work in this folder: read whatever of it is relevant first. You may search the web for sources. Do not ask questions back; make reasonable assumptions and state them. Reply with the finished write-up in Markdown: a short answer first, then the reasoning with the key steps shown (LaTeX for maths), what you checked and how, what remains uncertain, and sources with links. Say plainly which claims you verified and which you did not.
        """
    }

    /// A file name from the question: its first words, safe for the file system, with the date.
    static func fileName(_ question: String, date: Date) -> String {
        let words = question.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).prefix(7).joined(separator: "-")
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HHmm"
        return "\(f.string(from: date)) \(words.isEmpty ? "research" : String(words.prefix(60))).md"
    }

    func start(_ question: String, folder: String) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        let job = Job(id: UUID(), question: q, folder: folder, started: Date())
        jobs.insert(job, at: 0)
        // Make sure there is somewhere on the dock to see it.
        if let main = Store.shared.mainDock, !main.items.contains(where: { $0.kind == .widget && $0.value == "research" }) { Store.shared.addItem(.widget("research"), to: main.id) }
        processes[job.id] = ClaudeTool.run(Research.prompt(q), folder: URL(fileURLWithPath: folder), tools: Research.tools, timeout: 30 * 60) { [weak self] text in
            self?.finish(job.id, text: text)
        }
    }

    private func finish(_ id: UUID, text: String?) {
        processes[id] = nil
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[i].finished = Date()
        if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try? FileManager.default.createDirectory(at: Research.outputFolder, withIntermediateDirectories: true)
            let file = Research.outputFolder.appendingPathComponent(Research.fileName(jobs[i].question, date: jobs[i].started))
            let body = "# \(jobs[i].question)\n\n*Asked from Ledge on \(jobs[i].started.formatted(date: .abbreviated, time: .shortened)), in \(jobs[i].folder).*\n\n\(text)"
            if (try? body.write(to: file, atomically: true, encoding: .utf8)) != nil { jobs[i].file = file.path } else { jobs[i].failed = true }
        } else {
            jobs[i].failed = true
        }
        unseen += 1
        NSSound(named: "Glass")?.play()
    }

    func cancel(_ id: UUID) {
        processes[id]?.terminate()
    }

    func clearFinished() { jobs.removeAll { !$0.running } }
}

/// The Research tile: how many are running, and the list of answers.
struct ResearchTile: View {
    @Environment(\.dockEdge) var dockEdge
    @ObservedObject var research = Research.shared
    @ViewState private var open = false

    var body: some View {
        TileBox(active: open) {
            VStack(spacing: 2) {
                Image(systemName: research.running > 0 ? "sparkles" : "sparkle").font(.system(size: 17)).foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.34))
                    .modifier(Launching(on: research.running > 0))
                Text(research.running > 0 ? "\(research.running)" : "\(research.jobs.count)").font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            }
        }
        .overlay(alignment: .topTrailing) { if research.unseen > 0 { BadgeMark(text: "\(research.unseen)").offset(x: 3, y: -3) } }
        .popTap($open) { research.unseen = 0 }
        .help(research.running > 0 ? "Claude is researching (\(research.running) running)" : "Research: answers from Claude")
        .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Research").font(.headline)
                    Spacer()
                    Button("Open Folder") { NSWorkspace.shared.open(Research.outputFolder) }.disabled(!FileManager.default.fileExists(atPath: Research.outputFolder.path))
                    Button("Clear") { research.clearFinished() }.disabled(research.jobs.allSatisfy(\.running))
                }
                if research.jobs.isEmpty {
                    Text("Press Command-Space, type \u{201C}research\u{201D} and what you want looked into. Claude works on it in your research folder in the background and saves the answer here.").font(.caption).foregroundStyle(.secondary).frame(width: 320, alignment: .leading)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(research.jobs) { job in
                            HStack(spacing: 8) {
                                if job.running { ProgressView().controlSize(.small) } else { Image(systemName: job.failed ? "exclamationmark.triangle" : "doc.text").foregroundStyle(job.failed ? Color.orange : Color.secondary) }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(job.question).font(.system(size: 12)).lineLimit(2)
                                    Text(job.running ? "Working since \(job.started.formatted(date: .omitted, time: .shortened)) in \(URL(fileURLWithPath: job.folder).lastPathComponent)" : job.failed ? "No answer came back" : "Done \(job.finished?.formatted(date: .omitted, time: .shortened) ?? "")")
                                        .font(.system(size: 10)).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                if job.running { Button("Stop") { research.cancel(job.id) }.controlSize(.small) }
                            }
                            .padding(.vertical, 5).padding(.horizontal, 8)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                            .onTapGesture { if let f = job.file { NSWorkspace.shared.open(URL(fileURLWithPath: f)) } }
                            .help(job.file ?? job.question)
                        }
                    }
                }
                .frame(maxHeight: 320)
            }
            .padding(12).frame(width: 350)
        }
    }
}
