import AppKit
import Foundation

// desk: one command for the three apps (Ledge dock, NotchPad, Lumen), for you, for scripts, and for an assistant
// that works the Mac (it can run this in Terminal). It only uses the same shared files and notices the apps already
// use between themselves; it never sends anything anywhere.
//
//   desk status                     what is going on: Zen, the block under way, to-dos left
//   desk zen start [task] [minutes] start Zen everywhere (optionally for a task, for so many minutes)
//   desk zen stop
//   desk plan                       today's plan: blocks and to-dos (numbered)
//   desk plan change <words>        change today's plan ("push everything an hour"); the dock re-plans
//   desk todo done <n>              tick (or untick) to-do n of the plan
//   desk plan-panel                 open the dock's plan panel
//   desk task add <words>           add a task in NotchPad
//   desk note add <words>           save a note in NotchPad
//   desk open <address or words>    open a page (or a search) in Lumen
//   desk launcher | settings        the dock's launcher / Dock Settings
//   desk notch [page]               open NotchPad (clock, notes, tasks, code, sidekick, home, shelf, clipboard)

let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
let zenFile = support.appendingPathComponent("DeskZen/state.json")
let planFile = support.appendingPathComponent("Ledge/plan.json")

func post(_ name: String, object: String? = nil) {
    DistributedNotificationCenter.default().postNotificationName(.init(name), object: object, userInfo: nil, deliverImmediately: true)
    // Give the notice a moment to leave before the tool exits.
    RunLoop.current.run(until: Date().addingTimeInterval(0.15))
}

func readJSON(_ url: URL) -> [String: Any]? {
    (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
}

func writeJSON(_ o: [String: Any], to url: URL) -> Bool {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) else { return false }
    return (try? d.write(to: url, options: .atomic)) != nil
}

func dayKey(_ date: Date = Date()) -> String {
    let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}

func clock(_ minutes: Int) -> String {
    let h = minutes / 60 % 24, m = minutes % 60
    return String(format: "%d:%02d %@", h % 12 == 0 ? 12 : h % 12, m, h < 12 ? "AM" : "PM")
}

/// The Zen state to write for a start: the shared contract (on, since, task?, until?).
func zenState(task: String, minutes: Int?, now: Date) -> [String: Any] {
    let ms = (now.timeIntervalSince1970 * 1000).rounded()
    var o: [String: Any] = ["on": true, "since": ms]
    if !task.isEmpty { o["task"] = task }
    if let minutes, minutes > 0 { o["until"] = ms + Double(minutes) * 60_000 }
    return o
}

/// "ACT prep 50" → task "ACT prep", 50 minutes. A trailing whole number from 1 to 600 is the minutes.
func zenArgs(_ words: [String]) -> (task: String, minutes: Int?) {
    var w = words
    var minutes: Int?
    if let last = w.last, let n = Int(last), (1...600).contains(n) { minutes = n; w.removeLast() }
    return (w.joined(separator: " "), minutes)
}

func todayPlan() -> [String: Any]? {
    guard let p = readJSON(planFile), p["day"] as? String == dayKey() else { return nil }
    return p
}

func planText(_ p: [String: Any], nowMinute: Int) -> String {
    var lines: [String] = []
    if let note = p["note"] as? String, !note.isEmpty { lines.append(note) }
    for b in p["blocks"] as? [[String: Any]] ?? [] {
        let s = b["start"] as? Int ?? 0, e = b["end"] as? Int ?? 0
        let mark = s <= nowMinute && nowMinute < e ? "> " : "  "
        lines.append("\(mark)\(clock(s)) - \(clock(e))  \(b["title"] as? String ?? "")")
    }
    let todos = p["todos"] as? [[String: Any]] ?? []
    if !todos.isEmpty { lines.append("To do:") }
    for (i, t) in todos.enumerated() {
        lines.append("  \(i + 1). [\((t["done"] as? Bool ?? false) ? "x" : " ")] \(t["title"] as? String ?? "")")
    }
    return lines.joined(separator: "\n")
}

/// An address as it is; anything else as a web search.
func address(_ t: String) -> URL? {
    let lower = t.lowercased()
    if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return URL(string: t) }
    if !t.contains(" "), t.range(of: "^[a-z0-9.-]+\\.[a-z]{2,}(/.*)?$", options: [.regularExpression, .caseInsensitive]) != nil { return URL(string: "https://" + t) }
    var c = URLComponents(string: "https://www.google.com/search")
    c?.queryItems = [URLQueryItem(name: "q", value: t)]
    return c?.url
}

func notchLink(_ host: String, _ name: String, _ value: String) -> URL? {
    var c = URLComponents()
    c.scheme = "notchpad"
    c.host = host
    c.queryItems = [URLQueryItem(name: name, value: value)]
    return c.url
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func selfTest() -> Never {
    var failed = 0
    func check(_ name: String, _ ok: Bool) { print("\(ok ? "ok  " : "FAIL") \(name)"); if !ok { failed += 1 } }
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let z = zenState(task: "ACT prep", minutes: 50, now: now)
    check("zen: a timed session carries on, since, task and until", z["on"] as? Bool == true && z["since"] as? Double == 1_800_000_000_000 && z["task"] as? String == "ACT prep" && z["until"] as? Double == 1_800_003_000_000)
    let open = zenState(task: "", minutes: nil, now: now)
    check("zen: an open session has no task and no end", open["task"] == nil && open["until"] == nil)
    check("zen: a trailing number is the minutes", zenArgs(["ACT", "prep", "50"]).task == "ACT prep" && zenArgs(["ACT", "prep", "50"]).minutes == 50 && zenArgs(["chapter", "2026"]).minutes == nil && zenArgs([]).task == "")
    let plan: [String: Any] = ["note": "Physics first.", "blocks": [["title": "Physics", "start": 540, "end": 630], ["title": "Lunch", "start": 720, "end": 765]], "todos": [["title": "ISCO", "done": false], ["title": "Quiz", "done": true]]]
    let text = planText(plan, nowMinute: 600)
    check("plan: blocks with the one under way marked, to-dos numbered", text.contains("> 9:00 AM - 10:30 AM  Physics") && text.contains("  12:00 PM - 12:45 PM  Lunch") && text.contains("1. [ ] ISCO") && text.contains("2. [x] Quiz"))
    check("open: an address as it is, words as a search", address("arxiv.org/abs/1")?.absoluteString == "https://arxiv.org/abs/1" && address("https://a.b/c")?.host == "a.b" && address("kerr newman isco")?.absoluteString == "https://www.google.com/search?q=kerr%20newman%20isco")
    check("notch: words are carried safely in the link", notchLink("task", "title", "email Ms. Carter & co?")?.absoluteString == "notchpad://task?title=email%20Ms.%20Carter%20%26%20co?")
    check("clock", clock(570) == "9:30 AM" && clock(0) == "12:00 AM")
    exit(failed == 0 ? 0 : 1)
}

let args = Array(CommandLine.arguments.dropFirst())
let rest = Array(args.dropFirst())
let now = Date()
let nowMinute = Calendar.current.component(.hour, from: now) * 60 + Calendar.current.component(.minute, from: now)

switch args.first ?? "help" {
case "--self-test": selfTest()

case "status":
    let z = readJSON(zenFile)
    if z?["on"] as? Bool == true {
        var line = "Zen: on"
        if let t = z?["task"] as? String, !t.isEmpty { line += " (\(t))" }
        if let u = z?["until"] as? Double { line += ", \(max(0, Int((u / 1000 - now.timeIntervalSince1970) / 60))) min left" }
        print(line)
    } else { print("Zen: off") }
    if let p = todayPlan() {
        let blocks = p["blocks"] as? [[String: Any]] ?? []
        if let b = blocks.first(where: { ($0["start"] as? Int ?? 0) <= nowMinute && nowMinute < ($0["end"] as? Int ?? 0) }) {
            print("Now: \(b["title"] as? String ?? "") until \(clock(b["end"] as? Int ?? 0))")
        } else if let b = blocks.first(where: { ($0["start"] as? Int ?? 0) > nowMinute }) {
            print("Next: \(b["title"] as? String ?? "") at \(clock(b["start"] as? Int ?? 0))")
        }
        let left = (p["todos"] as? [[String: Any]] ?? []).filter { !($0["done"] as? Bool ?? false) }.count
        print("To do: \(left) left")
    } else { print("Plan: none for today") }

case "zen":
    switch rest.first {
    case "start":
        let a = zenArgs(Array(rest.dropFirst()))
        guard writeJSON(zenState(task: a.task, minutes: a.minutes, now: now), to: zenFile) else { fail("Could not write the Zen state.") }
        post("com.naman.zen.changed")
        print("Zen started" + (a.task.isEmpty ? "" : " for \(a.task)") + (a.minutes.map { " (\($0) min)" } ?? ""))
    case "stop":
        guard writeJSON(["on": false, "since": (now.timeIntervalSince1970 * 1000).rounded()], to: zenFile) else { fail("Could not write the Zen state.") }
        post("com.naman.zen.changed")
        print("Zen stopped")
    default: fail("desk zen start [task] [minutes] | desk zen stop")
    }

case "plan" where rest.first == "change":
    let words = rest.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespaces)
    guard !words.isEmpty else { fail("desk plan change <what to change>") }
    guard todayPlan() != nil else { fail("No plan for today yet. `desk plan-panel` opens the planner.") }
    guard NSWorkspace.shared.runningApplications.contains(where: { $0.localizedName == "Ledge" }) else { fail("The dock (Ledge) is not running.") }
    post("com.naman.ledge.plan.change", object: words)
    print("Asked the dock to change the plan: \(words). It takes up to a minute; `desk plan` shows the result.")

case "plan":
    guard let p = todayPlan() else { print("No plan for today. `desk plan-panel` opens the planner."); exit(0) }
    print(planText(p, nowMinute: nowMinute))

case "todo":
    guard rest.first == "done", rest.count > 1, let n = Int(rest[1]) else { fail("desk todo done <number>") }
    guard var p = todayPlan(), var todos = p["todos"] as? [[String: Any]], (1...max(todos.count, 1)).contains(n), !todos.isEmpty else { fail("No such to-do in today's plan.") }
    let done = !(todos[n - 1]["done"] as? Bool ?? false)
    todos[n - 1]["done"] = done
    p["todos"] = todos
    guard writeJSON(p, to: planFile) else { fail("Could not save the plan.") }
    post("com.naman.plan.changed", object: "desk")
    print("\(done ? "Done" : "Not done"): \(todos[n - 1]["title"] as? String ?? "")")

case "plan-panel": post("com.naman.ledge.plan"); print("Opened the plan panel")
case "launcher": post("com.naman.ledge.launcher"); print("Opened the launcher")
case "settings": post("com.naman.ledge.settings"); print("Opened Dock Settings")

case "task", "note":
    let kind = args[0]
    guard rest.first == "add", rest.count > 1 else { fail("desk \(kind) add <words>") }
    let words = rest.dropFirst().joined(separator: " ")
    guard let url = notchLink(kind, kind == "task" ? "title" : "text", words), NSWorkspace.shared.open(url) else { fail("NotchPad did not take it.") }
    print(kind == "task" ? "Task added: \(words)" : "Note saved")

case "open":
    guard !rest.isEmpty, let url = address(rest.joined(separator: " ")) else { fail("desk open <address or words>") }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = ["-a", "Lumen", url.absoluteString]
    try? p.run()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { fail("Lumen did not open it.") }
    print("Opened in Lumen: \(url.absoluteString)")

case "notch":
    guard let url = URL(string: "notchpad://open/" + (rest.first ?? "clock")), NSWorkspace.shared.open(url) else { fail("NotchPad did not open.") }
    print("Opened NotchPad")

default:
    print("""
    desk: one command for the dock, NotchPad and Lumen
      desk status
      desk zen start [task] [minutes]     desk zen stop
      desk plan                           desk todo done <n>        desk plan-panel
      desk plan change <what to change>
      desk task add <words>               desk note add <words>
      desk open <address or words>        (in Lumen)
      desk launcher | settings | notch [page]
    """)
}
