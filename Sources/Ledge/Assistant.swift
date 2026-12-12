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
        ClaudeTool.run(prompt(question, apps: names), timeout: 60) { text in done(text.flatMap { parse($0, apps: names) }) }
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
    static func run(_ prompt: String, timeout: TimeInterval, done: @escaping (String?) -> Void) {
        guard let tool = ZenAdvisor.tool else { return done(nil) }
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
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let text = String(data: data, encoding: .utf8)
            DispatchQueue.main.async { done(text?.isEmpty == false ? text : nil) }
        }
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
