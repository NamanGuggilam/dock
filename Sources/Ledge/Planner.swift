import AppKit
import Combine
import EventKit
import SwiftUI

/// The day planner. Each morning (the first time the Mac is used after 5 AM) a panel asks what the plan is. What you
/// type, today's calendar and what your inbox is waiting on go to Claude (the `claude` tool on this Mac, your own
/// account), which lays the day out: timed blocks around the events already there, a to-do list, the pages each
/// block needs, and any emails to draft. Nothing is changed until you press "Put it on my calendar": then the
/// blocks become calendar events (marked, so a new plan replaces them and never touches your own events), the
/// drafts are made in Gmail (never sent), and the plan stays one click away on the dock and in the Claude bar.
/// During the day, "Change the plan" takes a sentence ("physics ran long, move everything back an hour").
struct DayPlan: Codable, Equatable {
    struct Block: Codable, Equatable, Identifiable {
        var id = UUID().uuidString
        var title = ""
        /// Minutes from midnight.
        var start = 0
        var end = 0
        /// "focus" (work), "break", or "fixed" (an event that was already on the calendar: shown, never created).
        var kind = "focus"
        /// Pages to open for it: addresses, or plain words to search for.
        var links: [String] = []
    }
    struct Todo: Codable, Equatable, Identifiable {
        var id = UUID().uuidString
        var title = ""
        var done = false
        /// "you", "mail" or "calendar": where it came from.
        var from = "you"
    }
    struct Draft: Codable, Equatable, Identifiable {
        var id = UUID().uuidString
        var to = ""
        var subject = ""
        var body = ""
    }

    /// "2026-12-12".
    var day = ""
    var said = ""
    var note = ""
    var blocks: [Block] = []
    var todos: [Todo] = []
    var drafts: [Draft] = []
    /// The blocks are on the calendar.
    var applied = false

    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// "9:30", "14:05", "2:15 pm" → minutes from midnight.
    static func minutes(_ text: String) -> Int? {
        let t = text.lowercased().trimmingCharacters(in: .whitespaces)
        let pm = t.hasSuffix("pm"), am = t.hasSuffix("am")
        let parts = t.replacingOccurrences(of: "am", with: "").replacingOccurrences(of: "pm", with: "").trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard let h = parts.first.flatMap({ Int($0) }), (0...24).contains(h) else { return nil }
        let m = parts.count > 1 ? Int(parts[1]) ?? -1 : 0
        guard (0..<60).contains(m) else { return nil }
        var hour = h
        if pm, h < 12 { hour += 12 }
        if am, h == 12 { hour = 0 }
        return hour * 60 + m
    }

    static func clock(_ minutes: Int, twentyFour: Bool = false) -> String {
        let h = minutes / 60 % 24, m = minutes % 60
        if twentyFour { return String(format: "%d:%02d", h, m) }
        return String(format: "%d:%02d %@", h % 12 == 0 ? 12 : h % 12, m, h < 12 ? "AM" : "PM")
    }

    /// The block under way at a minute of the day, else the next one to start.
    func current(at minute: Int) -> Block? {
        blocks.first { $0.start <= minute && minute < $0.end } ?? blocks.first { $0.start > minute }
    }

    /// Claude's reply → a plan. The first JSON object in the text; blocks without a sensible time are dropped,
    /// overlapping or out-of-order ones are put in order, and everything is kept to a sane size.
    static func parse(_ reply: String, day: String, said: String) -> DayPlan? {
        guard let a = reply.firstIndex(of: "{"), let b = reply.lastIndex(of: "}"), a < b,
              let o = try? JSONSerialization.jsonObject(with: Data(reply[a...b].utf8)) as? [String: Any] else { return nil }
        func str(_ d: [String: Any], _ k: String, _ limit: Int = 200) -> String { String((d[k] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit)) }
        var plan = DayPlan(day: day, said: said, note: str(o, "note", 400))
        for d in (o["blocks"] as? [[String: Any]] ?? []).prefix(30) {
            guard let s = minutes(str(d, "start")), let e = minutes(str(d, "end")), e > s, !str(d, "title").isEmpty else { continue }
            let kind = ["focus", "break", "fixed"].contains(str(d, "kind")) ? str(d, "kind") : "focus"
            let links = (d["links"] as? [String] ?? []).map { String($0.trimmingCharacters(in: .whitespaces).prefix(300)) }.filter { !$0.isEmpty }.prefix(5)
            plan.blocks.append(Block(title: str(d, "title", 120), start: s, end: e, kind: kind, links: Array(links)))
        }
        plan.blocks.sort { $0.start < $1.start }
        for d in (o["todos"] as? [Any] ?? []).prefix(30) {
            if let t = d as? String, !t.isEmpty { plan.todos.append(Todo(title: String(t.prefix(160)))) }
            else if let t = d as? [String: Any], !str(t, "title").isEmpty {
                plan.todos.append(Todo(title: str(t, "title", 160), from: ["you", "mail", "calendar"].contains(str(t, "from")) ? str(t, "from") : "you"))
            }
        }
        for d in (o["drafts"] as? [[String: Any]] ?? []).prefix(5) where !str(d, "to").isEmpty {
            plan.drafts.append(Draft(to: str(d, "to", 200), subject: str(d, "subject", 200), body: str(d, "body", 4000)))
        }
        return plan.blocks.isEmpty && plan.todos.isEmpty ? nil : plan
    }

    /// What Claude is asked. `existing` is today's calendar as text; `waiting` what the inbox is waiting on;
    /// `current` the plan so far when this is a change during the day.
    static func prompt(said: String, now: Date, existing: String, waiting: [String], current: DayPlan? = nil, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: now)
        let nowText = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        var lines = [
            "You plan one person's day. Reply with ONLY a JSON object, no prose, in this form:",
            #"{"note": "<one short sentence on how the day is laid out>", "blocks": [{"title": "...", "start": "HH:MM", "end": "HH:MM", "kind": "focus" | "break" | "fixed", "links": ["<address or words to search for>"]}], "todos": [{"title": "...", "from": "you" | "mail" | "calendar"}], "drafts": [{"to": "<address or name>", "subject": "...", "body": "..."}]}"#,
            "Rules: 24-hour times, today only, nothing before \(nowText) (the time now) and nothing after 23:00.",
            "Events already on the calendar are fixed: repeat each one as a block with kind \"fixed\" at its own time and plan around it. Never move or drop one.",
            "Put the hardest work first while there is energy, in focus blocks of 25 to 90 minutes with a short break after each, and leave a meal break. Do not fill every minute: leave slack.",
            "\"links\": only when a block clearly needs pages open (research on a named topic, a named site): at most 3, as full addresses when you are sure of them, else as plain search words. Otherwise an empty list.",
            "\"todos\": every separate thing to get done today, short, one line each; mark the ones that came from the inbox list \"mail\".",
            "\"drafts\": only if they asked for an email to be drafted: write it plainly in their voice. Otherwise an empty list. Nothing is ever sent.",
            "",
            "Today's calendar:",
            existing.isEmpty ? "(nothing on it)" : existing,
        ]
        if !waiting.isEmpty { lines += ["", "Their inbox is waiting on:"] + waiting.prefix(8).map { "- " + $0 } }
        if let current, !current.blocks.isEmpty {
            lines += ["", "The plan so far (change it as asked, keep what still fits, keep done to-dos out):"]
            lines += current.blocks.map { "- \(clock($0.start, twentyFour: true))-\(clock($0.end, twentyFour: true)) \($0.title) [\($0.kind)]" }
            lines += current.todos.filter { !$0.done }.map { "- to do: \($0.title)" }
            lines += ["", "What they say now: " + String(said.prefix(1500))]
        } else {
            lines += ["", "What they want from today, in their words: " + String(said.prefix(1500))]
        }
        return lines.joined(separator: "\n")
    }

    /// The inbox question: what needs doing, as plain lines.
    static let inboxPrompt = "Search this Gmail inbox (in:inbox newer_than:4d, not promotions or social) and list what still needs this person to do something soon: a reply someone is waiting for, a deadline, a form, a meeting to confirm. At most 6, most pressing first. Reply with ONLY a JSON array of short strings, each like \"Reply to Ms. Carter about the recommendation letter (asked Tuesday)\". An empty array if nothing does. Do not open or change anything."

    static func parseWaiting(_ reply: String) -> [String] {
        guard let a = reply.firstIndex(of: "["), let b = reply.lastIndex(of: "]"), a < b,
              let list = try? JSONSerialization.jsonObject(with: Data(reply[a...b].utf8)) as? [Any] else { return [] }
        return list.compactMap { $0 as? String }.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)) }.filter { !$0.isEmpty }.prefix(6).map { $0 }
    }

    /// A link → what to open: an address as it is, anything else as a web search.
    static func address(_ link: String) -> URL? {
        let t = link.trimmingCharacters(in: .whitespaces)
        if t.lowercased().hasPrefix("http://") || t.lowercased().hasPrefix("https://") { return URL(string: t) }
        if !t.contains(" "), t.contains("."), let u = URL(string: "https://" + t) { return u }
        var c = URLComponents(string: "https://www.google.com/search")
        c?.queryItems = [URLQueryItem(name: "q", value: t)]
        return c?.url
    }
}

final class Planner: ObservableObject {
    static let shared = Planner()
    /// In the notes of every event the planner makes: how a new plan finds the old one's events.
    static let marker = "Planned by Ledge"

    enum Phase: Equatable { case asking, thinking, ready, failed(String) }

    @Published var plan: DayPlan?
    @Published var phase: Phase = .asking
    @Published var waiting: [String] = []
    @Published var gathering = false
    @Published var status = ""
    private let events = EKEventStore()
    private var bag = Set<AnyCancellable>()
    private let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Ledge/plan.json")

    /// Posted when the plan file changes, by whichever app changed it (NotchPad shows the plan and ticks to-dos too).
    static let changed = Notification.Name("com.naman.plan.changed")

    private init() {
        load()
        DistributedNotificationCenter.default().addObserver(forName: Planner.changed, object: nil, queue: .main) { [weak self] note in
            if note.object as? String != "Ledge" { self?.load() }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: file), let p = try? JSONDecoder().decode(DayPlan.self, from: data), p.day == DayPlan.dayKey(Date()) else { return }
        plan = p
        if phase != .thinking { phase = .ready }
    }

    private func announce() { DistributedNotificationCenter.default().postNotificationName(Planner.changed, object: "Ledge", userInfo: nil, deliverImmediately: true) }

    /// Watch for the first use of the Mac each morning.
    func start() {
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            ws.publisher(for: name).receive(on: RunLoop.main).sink { [weak self] _ in self?.morningCheck() }.store(in: &bag)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.morningCheck() }
    }

    /// Should the morning question be asked now? Once a day, from 5 AM to noon, and not when today has a plan.
    static func shouldAsk(now: Date, lastAsked: String, hasPlanToday: Bool, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: now)
        return (5..<12).contains(hour) && lastAsked != DayPlan.dayKey(now, calendar: calendar) && !hasPlanToday
    }

    func morningCheck() {
        let d = UserDefaults.standard
        guard Store.shared.config.morningPlan, Planner.shouldAsk(now: Date(), lastAsked: d.string(forKey: "planAskedDay") ?? "", hasPlanToday: plan?.day == DayPlan.dayKey(Date())) else { return }
        d.set(DayPlan.dayKey(Date()), forKey: "planAskedDay")
        // A moment after waking, so the panel does not appear under the lock screen's fade.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { PlanWindow.shared.show() }
    }

    /// What the inbox is waiting on (the main mailbox only; read-only).
    func gather() {
        guard !gathering, ZenAdvisor.tool != nil else { return }
        gathering = true
        ClaudeTool.run(DayPlan.inboxPrompt, model: "haiku", tools: ["mcp__claude_ai_Gmail__search_threads", "mcp__claude_ai_Gmail__get_thread"], timeout: 90) { [weak self] text in
            self?.gathering = false
            self?.waiting = text.map(DayPlan.parseWaiting) ?? []
        }
    }

    /// Lay the day out from what was typed. With a plan already there, this changes it.
    func make(_ said: String) {
        let text = said.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !waiting.isEmpty else { return }
        guard ZenAdvisor.tool != nil else { phase = .failed("Claude's command-line tool was not found on this Mac."); return }
        let before = plan?.day == DayPlan.dayKey(Date()) ? plan : nil
        phase = .thinking
        let prompt = DayPlan.prompt(said: text.isEmpty ? "Plan around what my inbox and calendar need." : text, now: Date(), existing: Organizer.agenda(days: 1), waiting: waiting, current: before)
        ClaudeTool.run(prompt, model: "sonnet", timeout: 120) { [weak self] reply in
            guard let self else { return }
            guard let reply, var p = DayPlan.parse(reply, day: DayPlan.dayKey(Date()), said: text) else {
                self.phase = before == nil ? .failed("No plan came back. Try again in a moment.") : .ready
                if before != nil { self.status = "The change did not come back; the plan is as it was." }
                return
            }
            // Done to-dos stay done across a change of plan.
            if let before { for i in p.todos.indices where before.todos.contains(where: { $0.done && $0.title == p.todos[i].title }) { p.todos[i].done = true } }
            let wasApplied = before?.applied == true
            self.plan = p
            self.phase = .ready
            self.status = ""
            self.save()
            if wasApplied { self.apply() } // the calendar follows a changed plan
        }
    }

    func toggle(_ todo: DayPlan.Todo) {
        guard let i = plan?.todos.firstIndex(where: { $0.id == todo.id }) else { return }
        plan?.todos[i].done.toggle()
        save()
    }

    func open(_ block: DayPlan.Block) {
        for link in block.links { if let u = DayPlan.address(link) { NSWorkspace.shared.open(u) } }
    }

    func clear() {
        removeEvents { [weak self] in
            self?.plan = nil
            self?.phase = .asking
            self?.status = ""
            try? FileManager.default.removeItem(at: self?.file ?? URL(fileURLWithPath: "/dev/null"))
            self?.announce()
        }
    }

    /// Put the blocks on the calendar (replacing the ones an earlier plan made today) and make the drafts.
    func apply() {
        guard var p = plan else { return }
        status = "Putting it on your calendar…"
        removeEvents { [weak self] in
            guard let self else { return }
            guard EKEventStore.authorizationStatus(for: .event) == .fullAccess, let cal = self.events.defaultCalendarForNewEvents else {
                self.status = "Allow Ledge in System Settings, Privacy & Security, Calendars."
                return
            }
            let midnight = Calendar.current.startOfDay(for: Date())
            var made = 0
            for b in p.blocks where b.kind != "fixed" {
                let e = EKEvent(eventStore: self.events)
                e.calendar = cal
                e.title = b.title
                e.startDate = midnight.addingTimeInterval(Double(b.start) * 60)
                e.endDate = midnight.addingTimeInterval(Double(b.end) * 60)
                e.notes = ([Planner.marker] + b.links).joined(separator: "\n")
                if (try? self.events.save(e, span: .thisEvent, commit: false)) != nil { made += 1 }
            }
            try? self.events.commit()
            let drafts = p.applied ? [] : p.drafts // drafts are made once, not again on every change
            p.applied = true
            self.plan = p
            self.save()
            self.status = "\(made) \(made == 1 ? "block is" : "blocks are") on your calendar."
            self.makeDrafts(drafts)
        }
    }

    /// Today's events that an earlier plan made. Only events carrying the marker are ever removed.
    private func removeEvents(then: @escaping () -> Void) {
        events.requestFullAccessToEvents { [weak self] ok, _ in
            DispatchQueue.main.async {
                guard let self, ok else { return then() }
                let start = Calendar.current.startOfDay(for: Date())
                let found = self.events.events(matching: self.events.predicateForEvents(withStart: start, end: start.addingTimeInterval(86_400), calendars: nil))
                for e in found where Planner.isOurs(notes: e.notes) { try? self.events.remove(e, span: .thisEvent, commit: false) }
                try? self.events.commit()
                then()
            }
        }
    }

    static func isOurs(notes: String?) -> Bool { notes?.hasPrefix(marker) == true }

    private func makeDrafts(_ drafts: [DayPlan.Draft]) {
        guard !drafts.isEmpty else { return }
        let ask = "Create these Gmail drafts exactly as written (do not send anything):\n" + drafts.map { "To: \($0.to)\nSubject: \($0.subject)\n\($0.body)" }.joined(separator: "\n---\n")
        _ = Google.run(ask, lines: 3) { [weak self] text in
            self?.status += text == nil ? " The drafts could not be made." : " \(drafts.count == 1 ? "1 draft is" : "\(drafts.count) drafts are") in Gmail."
        }
    }

    private func save() {
        guard let plan, let data = try? JSONEncoder().encode(plan) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        announce()
    }
}

// MARK: - The panel

final class PlanPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { PlanWindow.shared.close() }
    /// An accessory app has no Edit menu: route the usual editing keys to the text field ourselves.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, event.modifierFlags.intersection([.command, .shift, .option, .control]) == [.command] {
            let action: Selector? = switch event.charactersIgnoringModifiers?.lowercased() {
            case "v": #selector(NSText.paste(_:))
            case "c": #selector(NSText.copy(_:))
            case "x": #selector(NSText.cut(_:))
            case "a": #selector(NSText.selectAll(_:))
            case "z": Selector(("undo:"))
            default: nil
            }
            if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class PlanWindow {
    static let shared = PlanWindow()
    static let size = CGSize(width: 620, height: 640)
    private var panel: PlanPanel?

    func toggle() { panel?.isVisible == true ? close() : show() }

    func show() {
        if panel == nil {
            let inset: CGFloat = 28 // clear room for the glass's own edge
            let p = PlanPanel(contentRect: NSRect(x: 0, y: 0, width: PlanWindow.size.width + inset * 2, height: PlanWindow.size.height + inset * 2),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.level = .modalPanel
            p.isMovableByWindowBackground = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isReleasedWhenClosed = false
            p.contentView = FirstClickHostingView(rootView: PlanView().padding(inset))
            panel = p
        }
        guard let panel, let screen = NSScreen.main else { return }
        let f = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.maxY - panel.frame.height - 40))
        panel.orderFrontRegardless()
        panel.makeKey()
        focusTyping(tries: 6)
        // The inbox is read a moment later, so starting that work never competes with the panel appearing.
        if Planner.shared.plan == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { Planner.shared.gather() }
        }
    }

    /// Put the cursor in the text box the moment the panel is up, so you can type straight away. (The view's own
    /// request can arrive before the panel may take keys, and is then lost.) Tried again briefly while the view
    /// is still being built.
    private func focusTyping(tries: Int) {
        guard let panel, panel.isVisible else { return }
        if !(panel.firstResponder is NSTextView), let box = PlanWindow.textBox(in: panel.contentView) {
            panel.makeKey()
            panel.makeFirstResponder(box)
        }
        guard tries > 1, !(panel.firstResponder is NSTextView) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.focusTyping(tries: tries - 1) }
    }

    /// The first text box you can type in under a view.
    static func textBox(in view: NSView?) -> NSView? {
        guard let view else { return nil }
        if let t = view as? NSTextView, t.isEditable { return t }
        if let f = view as? NSTextField, f.isEditable { return f }
        for sub in view.subviews { if let found = textBox(in: sub) { return found } }
        return nil
    }

    func close() { panel?.orderOut(nil) }

    /// `LEDGE_PLAN_SHOT=<file>`: a picture of the panel with a sample plan (nothing is read, asked or saved).
    static func save(to path: String) {
        let sample = DayPlan(day: "sample", said: "", note: "Physics first while you are fresh, the essay after lunch.", blocks: [
            .init(title: "Kerr–Newman ISCO derivation", start: 9 * 60, end: 10 * 60 + 30, kind: "focus", links: ["Kerr-Newman ISCO charged black hole"]),
            .init(title: "Break", start: 10 * 60 + 30, end: 10 * 60 + 45, kind: "break"),
            .init(title: "AP Seminar IRR draft", start: 10 * 60 + 45, end: 12 * 60, kind: "focus"),
            .init(title: "Lunch", start: 12 * 60, end: 12 * 60 + 45, kind: "break"),
            .init(title: "test event", start: 16 * 60, end: 16 * 60 + 20, kind: "fixed"),
        ], todos: [.init(title: "Finish the ISCO section"), .init(title: "Reply about the recommendation letter", from: "mail"), .init(title: "Submit the Spanish quiz", done: true)],
        drafts: [.init(to: "teacher@example.com", subject: "Recommendation letter", body: "…")])
        let host = NSHostingView(rootView: PlanView(sample: sample).frame(width: size.width, height: size.height).background(Color(white: 0.16)).environment(\.colorScheme, .dark))
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        w.contentView = host
        host.layoutSubtreeIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }
}

struct PlanView: View {
    @ObservedObject var planner = Planner.shared
    /// A fixed plan to draw (pictures); nil shows the live one.
    var sample: DayPlan? = nil
    @ViewState private var said = ""
    @ViewState private var change = ""
    @FocusState private var typing: Bool

    private var plan: DayPlan? { sample ?? planner.plan }
    private var showsPlan: Bool { sample != nil || (planner.phase == .ready && planner.plan != nil) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if showsPlan, let plan { planBody(plan) } else { asking }
        }
        .padding(22)
        .frame(width: PlanWindow.size.width, height: PlanWindow.size.height, alignment: .top)
        .modifier(Glassy(radius: 30))
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Date().formatted(.dateTime.weekday(.wide).month(.wide).day())).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Text(showsPlan ? "Today" : PlanView.greeting(hour: Calendar.current.component(.hour, from: Date())))
                    .font(.system(size: 26, weight: .bold, design: .rounded))
            }
            Spacer()
            Button { PlanWindow.shared.close() } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 26, height: 26).background(Circle().fill(Color.primary.opacity(0.1))) }
                .buttonStyle(.plain).help("Close (Esc)")
        }
    }

    static func greeting(hour: Int) -> String {
        switch hour {
        case 5..<12: "Good morning. What's the plan?"
        case 12..<18: "What's the plan for the rest of today?"
        default: "What's the plan for tonight?"
        }
    }

    private var asking: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextEditor(text: $said)
                .font(.system(size: 15)).scrollContentBackground(.hidden).focused($typing)
                .padding(10).frame(height: 150)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.07)))
                .overlay(alignment: .topLeading) {
                    if said.isEmpty {
                        Text("Say it however it comes out: \u{201C}Kerr\u{2013}Newman derivation, finish the IRR draft, email Ms. Carter about the letter, gym at 5.\u{201D}")
                            .font(.system(size: 15)).foregroundStyle(.tertiary).padding(.horizontal, 15).padding(.vertical, 18).allowsHitTesting(false)
                    }
                }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("YOUR INBOX IS WAITING ON").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    if planner.gathering { ProgressView().controlSize(.mini) }
                }
                if planner.waiting.isEmpty {
                    Text(planner.gathering ? "Reading your inbox…" : "Nothing found that needs you.").font(.system(size: 12.5)).foregroundStyle(.secondary)
                } else {
                    ForEach(planner.waiting, id: \.self) { w in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "envelope").font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 2)
                            Text(w).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            if case .failed(let why) = planner.phase { Text(why).font(.system(size: 12)).foregroundStyle(.orange) }
            HStack {
                Text("It reads today's calendar and that inbox. Nothing changes until you say so.").font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                if planner.phase == .thinking {
                    ProgressView().controlSize(.small)
                    Text("Laying out the day…").font(.system(size: 12.5)).foregroundStyle(.secondary)
                } else {
                    Button("Plan my day") { planner.make(said) }
                        .keyboardShortcut(.return, modifiers: .command).buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(said.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && planner.waiting.isEmpty)
                }
            }
        }
        .onAppear { typing = true }
    }

    private func planBody(_ plan: DayPlan) -> some View {
        let now = Calendar.current.component(.hour, from: Date()) * 60 + Calendar.current.component(.minute, from: Date())
        return VStack(alignment: .leading, spacing: 12) {
            if !plan.note.isEmpty { Text(plan.note).font(.system(size: 13)).foregroundStyle(.secondary) }
            ScrollView {
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("SCHEDULE").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        ForEach(plan.blocks) { b in blockRow(b, live: sample == nil && b.start <= now && now < b.end, past: sample == nil && b.end <= now) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("TO DO").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        ForEach(plan.todos) { t in
                            Button { planner.toggle(t) } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: t.done ? "checkmark.circle.fill" : "circle").font(.system(size: 15)).foregroundStyle(t.done ? Color.green : Color.secondary)
                                    Text(t.title).font(.system(size: 13)).strikethrough(t.done).foregroundStyle(t.done ? .secondary : .primary)
                                        .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                                    if t.from == "mail" { Image(systemName: "envelope").font(.system(size: 10)).foregroundStyle(.secondary).padding(.top, 3) }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        if !plan.drafts.isEmpty {
                            Text("EMAIL DRAFTS").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 6)
                            ForEach(plan.drafts) { d in
                                Label("\(d.to): \(d.subject)", systemImage: "square.and.pencil").font(.system(size: 12.5)).lineLimit(2)
                            }
                        }
                    }
                    .frame(width: 220, alignment: .leading)
                }
            }
            HStack(spacing: 8) {
                TextField("Change the plan: \u{201C}physics ran long, push everything an hour\u{201D}", text: $change)
                    .textFieldStyle(.plain).font(.system(size: 13)).padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
                    .onSubmit { submitChange() }
                if planner.phase == .thinking { ProgressView().controlSize(.small) }
            }
            HStack {
                Text(planner.status).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Button("Start over") { planner.clear() }.controlSize(.large)
                Button(plan.applied ? "On your calendar" : "Put it on my calendar") { planner.apply() }
                    .buttonStyle(.borderedProminent).controlSize(.large).disabled(plan.applied || sample != nil)
            }
        }
    }

    private func submitChange() {
        let text = change.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        change = ""
        planner.make(text)
    }

    private func blockRow(_ b: DayPlan.Block, live: Bool, past: Bool) -> some View {
        let tint: Color = b.kind == "break" ? .green : b.kind == "fixed" ? .blue : .primary
        return HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(tint.opacity(b.kind == "focus" ? 0.55 : 0.8)).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(b.title).font(.system(size: 13.5, weight: b.kind == "break" ? .regular : .semibold)).lineLimit(2)
                Text("\(DayPlan.clock(b.start)) \u{2013} \(DayPlan.clock(b.end))").font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if !b.links.isEmpty {
                Button { planner.open(b) } label: { Image(systemName: "safari").font(.system(size: 13)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Open: " + b.links.joined(separator: ", "))
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(live ? 0.14 : 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(live ? Color.accentColor.opacity(0.7) : Color.clear, lineWidth: 1))
        .opacity(past ? 0.45 : 1)
    }
}

/// The dock tile: what you should be on now (or next), and the day's to-dos left. Click for the plan.
struct PlanTile: View {
    let compact: Bool
    @ObservedObject var planner = Planner.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            let minute = Calendar.current.component(.hour, from: ctx.date) * 60 + Calendar.current.component(.minute, from: ctx.date)
            let today = planner.plan?.day == DayPlan.dayKey(ctx.date) ? planner.plan : nil
            let block = today?.current(at: minute)
            let left = today?.todos.filter { !$0.done }.count ?? 0
            TileBox {
                if compact {
                    VStack(spacing: 2) {
                        Image(systemName: "list.bullet.clipboard").font(.system(size: 17))
                        if today != nil { Text("\(left)").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary) }
                    }
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: "list.bullet.clipboard").font(.system(size: 19))
                        VStack(alignment: .leading, spacing: 1) {
                            if let block {
                                Text(block.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                                Text(block.start <= minute ? "until \(DayPlan.clock(block.end)) · \(left) to do" : "at \(DayPlan.clock(block.start)) · \(left) to do")
                                    .font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                            } else {
                                Text(today == nil ? "Plan my day" : "Done for today").font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                                Text(today == nil ? "Click to start" : "\(left) to do").font(.system(size: 10.5)).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                }
            }
        }
        .onTapGesture { PlanWindow.shared.toggle() }
        .help("Today's plan")
    }
}

enum PlanWidgets {
    static let defs: [WidgetDef] = [
        WidgetDef("plan", "Today's plan", "Ledge", "list.bullet.clipboard", span: 3) { PlanTile(compact: $0) },
    ]

    static func selfChecks() -> [(String, Bool)] {
        let reply = #"Here: {"note": "Physics first.", "blocks": [{"title": "Lunch", "start": "12:00", "end": "12:45", "kind": "break"}, {"title": "Kerr-Newman", "start": "9:00", "end": "10:30", "kind": "focus", "links": ["Kerr-Newman ISCO", "https://arxiv.org"]}, {"title": "bad", "start": "x", "end": "11:00"}, {"title": "backwards", "start": "15:00", "end": "14:00"}], "todos": ["Finish ISCO", {"title": "Reply to Ms. Carter", "from": "mail"}], "drafts": [{"to": "a@b.org", "subject": "Letter", "body": "Hi"}]} done"#
        let p = DayPlan.parse(reply, day: "2026-12-12", said: "x")
        let cal = Calendar(identifier: .gregorian)
        func at(_ h: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: h))! }
        let prompt = DayPlan.prompt(said: "physics, essay", now: at(9), existing: "16:00 test event", waiting: ["Reply to Ms. Carter"], calendar: cal)
        return [
            ("plan: times are read in 24-hour and 12-hour forms", DayPlan.minutes("9:30") == 570 && DayPlan.minutes("14:05") == 845 && DayPlan.minutes("2:15 pm") == 855 && DayPlan.minutes("12:00 am") == 0 && DayPlan.minutes("25:00") == nil && DayPlan.minutes("x") == nil),
            ("plan: the reply's blocks are kept in order; ones without a sensible time are dropped", p?.blocks.map(\.title) == ["Kerr-Newman", "Lunch"] && p?.blocks.first?.links.count == 2 && p?.blocks.last?.kind == "break"),
            ("plan: to-dos come as words or as objects; drafts are kept", p?.todos.map(\.title) == ["Finish ISCO", "Reply to Ms. Carter"] && p?.todos.last?.from == "mail" && p?.drafts.first?.to == "a@b.org"),
            ("plan: a reply with nothing in it is no plan", DayPlan.parse("sorry", day: "d", said: "") == nil && DayPlan.parse(#"{"blocks": [], "todos": []}"#, day: "d", said: "") == nil),
            ("plan: the question carries the time now, the calendar, the inbox and the words", prompt.contains("nothing before 09:00") && prompt.contains("16:00 test event") && prompt.contains("- Reply to Ms. Carter") && prompt.contains("physics, essay") && prompt.contains("Nothing is ever sent")),
            ("plan: a change carries the plan so far", p.map { DayPlan.prompt(said: "push an hour", now: at(11), existing: "", waiting: [], current: $0, calendar: cal).contains("- 9:00-10:30 Kerr-Newman [focus]") } == true),
            ("plan: asked once a morning, not after noon, not when today is planned", Planner.shouldAsk(now: at(7), lastAsked: "2026-12-11", hasPlanToday: false, calendar: cal) && !Planner.shouldAsk(now: at(7), lastAsked: "2026-12-12", hasPlanToday: false, calendar: cal) && !Planner.shouldAsk(now: at(13), lastAsked: "", hasPlanToday: false, calendar: cal) && !Planner.shouldAsk(now: at(4), lastAsked: "", hasPlanToday: false, calendar: cal) && !Planner.shouldAsk(now: at(8), lastAsked: "", hasPlanToday: true, calendar: cal)),
            ("plan: only events the planner made are ever removed", Planner.isOurs(notes: "Planned by Ledge\nhttps://x.org") && !Planner.isOurs(notes: "my own note") && !Planner.isOurs(notes: nil)),
            ("plan: a link opens as an address, or as a search", DayPlan.address("https://arxiv.org/abs/1")?.host == "arxiv.org" && DayPlan.address("arxiv.org")?.absoluteString == "https://arxiv.org" && DayPlan.address("Kerr-Newman ISCO")?.absoluteString.contains("google.com/search?q=Kerr-Newman%20ISCO") == true),
            ("plan: the block under way, else the next", p?.current(at: 600)?.title == "Kerr-Newman" && p?.current(at: 660)?.title == "Lunch" && p?.current(at: 800) == nil),
            ("plan: the panel finds its text box to put the cursor in", {
                let outer = NSView(), mid = NSView(), label = NSTextField(labelWithString: "x"), box = NSTextView()
                outer.addSubview(label); outer.addSubview(mid); mid.addSubview(box)
                let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
                let host = NSHostingView(rootView: PlanView())
                w.contentView = host
                host.layoutSubtreeIfNeeded()
                return PlanWindow.textBox(in: outer) === box && PlanWindow.textBox(in: label) == nil && PlanWindow.textBox(in: host) != nil
            }()),
            ("style: dark glass counts as dark, plain and light looks do not", DockStyle.darkGlass.isDark && !DockStyle().isDark && !DockStyle(backdrop: .solid, tint: "#F4F4F6", tintStrength: 0.9).isDark && DockStyle(backdrop: .solid, tint: "#15161C", tintStrength: 0.92).isDark),
            ("style: plain glass docks turn dark glass on upgrade, coloured ones stay", {
                let old = ##"{"version": 7, "docks": [{"name": "A", "main": true, "style": {"backdrop": "glass", "tint": "", "tintStrength": 0.35}}, {"name": "B", "style": {"backdrop": "glass", "tint": "#3D8BFF", "tintStrength": 0.4}}]}"##
                guard let c = ConfigCodec.decode(Data(old.utf8), dockApps: { [] }), c.docks.count == 2 else { return false }
                return c.version == 9 && c.docks[0].items.contains { $0.value == "plan" } && !c.docks[1].items.contains { $0.value == "plan" } && c.docks[0].style.isDark && c.docks[0].style.backdrop == .glass && c.docks[1].style.tint == "#3D8BFF"
            }()),
            ("plan: a change sent from outside is trimmed; empty or huge ones are dropped", Remote.planWords("  push an hour \n") == "push an hour" && Remote.planWords("  ") == nil && Remote.planWords(nil) == nil && Remote.planWords(String(repeating: "x", count: 700)) == nil),
            ("style: a dark dock's layer follows the strength and is never opaque", GlassBackground.darkFill(0.5) > 0.55 && GlassBackground.darkFill(1) == 0.8 && GlassBackground.darkFill(0.05) == 0.3),
            ("apps strip: along the top, only what is running, always visible", { let d = Dock.appsStrip; return d.edge == .top && !d.floating && d.items.isEmpty && d.showRunning && d.rest == .shown && !d.main && d.style.isDark && d.style.tile < 44 }()),
            ("plan: the inbox list is read from a JSON array", DayPlan.parseWaiting(#"Sure: ["Reply to A", "", "Form due Friday"]"#) == ["Reply to A", "Form due Friday"] && DayPlan.parseWaiting("none").isEmpty),
        ]
    }
}
