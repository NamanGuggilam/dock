import AppKit
import EventKit
import SwiftUI

/// Productivity widgets: a note, a to-do list, calendar and reminders, a water counter and a countdown.
/// Everything stays on this Mac: the calendar and reminders are read through macOS (EventKit), the rest is kept in
/// UserDefaults under "prod." keys. Nothing here uses the network.
enum ProductivityWidgets {
    static let defs: [WidgetDef] = [
        WidgetDef("note", "Note", "Productivity", "note.text", span: 3.7) { compact in NoteTile(compact: compact) },
        WidgetDef("todo", "To-do list", "Productivity", "checklist", span: 4) { compact in TodoTile(compact: compact) },
        WidgetDef("nextEvent", "Next event", "Productivity", "calendar", span: 3.6) { compact in NextEventTile(compact: compact) },
        WidgetDef("agenda", "Agenda", "Productivity", "calendar.day.timeline.left", span: 3.6) { compact in AgendaTile(compact: compact) },
        WidgetDef("dateEvents", "Date with next events", "Time", "calendar.badge.clock", span: 3.6) { compact in DateEventsTile(compact: compact) },
        WidgetDef("reminders", "Reminders", "Productivity", "list.bullet.circle", span: 3.2) { compact in RemindersTile(compact: compact) },
        WidgetDef("water", "Drink water", "Productivity", "drop.fill", span: 2) { compact in WaterTile(compact: compact) },
        WidgetDef("countdown", "Countdown to a date", "Productivity", "hourglass", span: 2.4) { compact in CountdownTile(compact: compact) },
    ]

    /// Checks of this group's pure logic, run by `Ledge --self-test`: (what is checked, whether it holds).
    /// They never touch EventKit, UserDefaults or the network.
    static func selfChecks() -> [(String, Bool)] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        func at(_ day: Int, _ h: Int, _ m: Int = 0) -> Date {
            cal.date(from: DateComponents(year: 2026, month: 3, day: day, hour: h, minute: m))!
        }
        let now = at(10, 10, 22)
        func ev(_ title: String, _ s: Date, _ e: Date, allDay: Bool = false) -> EventInfo {
            EventInfo(id: title, title: title, start: s, end: e, allDay: allDay, url: nil, location: "", notes: "", colour: nil)
        }
        let past = ev("past", at(10, 8), at(10, 9))
        let under = ev("under", at(10, 10), at(10, 11))
        let soon = ev("soon", at(10, 10, 30), at(10, 11, 15))
        let tomorrow = ev("tomorrow", at(11, 9), at(11, 10))
        let allDay = ev("allday", at(10, 0), at(11, 0), allDay: true)
        let list = EventLogic.upcoming([tomorrow, soon, past, allDay, under], now: now)
        let next = EventLogic.upcoming([past, soon, tomorrow], now: now).first

        var checks: [(String, Bool)] = []
        checks.append(("events: past and all-day events are skipped, the rest sorted", list.map(\.title) == ["under", "soon", "tomorrow"]))
        checks.append(("events: the next event is the first one still to come", next?.title == "soon"))
        checks.append(("events: one under way is picked before a later one", list.first?.title == "under"))
        checks.append(("events: a time range with minutes to go", EventLogic.summary(soon, now: now, calendar: cal) == "10:30 - 11:15 · in 8 min"))
        checks.append(("events: under way says now", EventLogic.summary(under, now: now, calendar: cal) == "10:00 - 11:00 · now"))
        checks.append(("events: tomorrow's event says Tomorrow", EventLogic.summary(tomorrow, now: now, calendar: cal) == "Tomorrow 9:00 - 10:00"))
        checks.append(("events: more than an hour away", EventLogic.relative(minutes: 125) == "in 2 h 5 min"))
        checks.append(("events: an exact number of hours", EventLogic.relative(minutes: 120) == "in 2 h"))
        checks.append(("events: remaining today counts only today", EventLogic.leftToday(list, now: now, calendar: cal).count == 2))
        checks.append(("meeting link: zoom in the notes", EventLogic.meetingLink(url: nil, location: "", notes: "Join https://us02web.zoom.us/j/123456?pwd=abc now")?.host == "us02web.zoom.us"))
        checks.append(("meeting link: meet in the location", EventLogic.meetingLink(url: nil, location: "https://meet.google.com/abc-defg-hij", notes: "")?.host == "meet.google.com"))
        checks.append(("meeting link: teams as the event URL", EventLogic.meetingLink(url: URL(string: "https://teams.microsoft.com/l/meetup-join/xyz"), location: "", notes: "") != nil))
        checks.append(("meeting link: an ordinary link is not one", EventLogic.meetingLink(url: URL(string: "https://example.com/agenda"), location: "Room 4", notes: "see https://example.com/doc") == nil))

        func rem(_ t: String, _ due: Date?, time: Bool = true) -> ReminderInfo { ReminderInfo(id: t, title: t, due: due, hasTime: time) }
        let late = rem("late", at(9, 12))
        let todayLater = rem("todayLater", at(10, 22, 24))
        let todayEarly = rem("todayEarly", at(10, 11))
        let dateOnlyToday = rem("dateOnlyToday", at(10, 0), time: false)
        let dateOnlyYesterday = rem("dateOnlyYesterday", at(9, 0), time: false)
        let nextWeek = rem("nextWeek", at(17, 9))
        let tom = rem("tom", at(11, 8))
        let none = rem("none", nil)
        checks.append(("reminders: overdue by time", ReminderLogic.bucket(late, now: now, calendar: cal) == .overdue))
        checks.append(("reminders: later today is today", ReminderLogic.bucket(todayLater, now: now, calendar: cal) == .today))
        checks.append(("reminders: a date-only reminder for today is not overdue", ReminderLogic.bucket(dateOnlyToday, now: now, calendar: cal) == .today))
        checks.append(("reminders: a date-only reminder for yesterday is overdue", ReminderLogic.bucket(dateOnlyYesterday, now: now, calendar: cal) == .overdue))
        checks.append(("reminders: next week is later, none is undated", ReminderLogic.bucket(nextWeek, now: now, calendar: cal) == .later && ReminderLogic.bucket(none, now: now, calendar: cal) == .undated))
        let sorted = ReminderLogic.sorted([none, nextWeek, todayLater, tom, late, todayEarly], now: now, calendar: cal)
        checks.append(("reminders: sorted overdue, today, later, undated", sorted.map(\.title) == ["late", "todayEarly", "todayLater", "tom", "nextWeek", "none"]))
        checks.append(("reminders: count due today or overdue", ReminderLogic.dueCount([none, nextWeek, todayLater, late, tom], now: now, calendar: cal) == 2))
        checks.append(("reminders: label for a time today", ReminderLogic.label(todayLater, now: now, calendar: cal)?.text == "22:24"))
        checks.append(("reminders: label for overdue", ReminderLogic.label(late, now: now, calendar: cal)?.overdue == true && ReminderLogic.label(late, now: now, calendar: cal)?.text == "Overdue"))
        checks.append(("reminders: label for tomorrow", ReminderLogic.label(tom, now: now, calendar: cal)?.text == "Tomorrow"))
        checks.append(("reminders: no label without a due date", ReminderLogic.label(none, now: now, calendar: cal) == nil))

        var items: [TodoItem] = []
        items = TodoLogic.add("  Buy milk ", to: items)
        items = TodoLogic.add("   ", to: items)
        items = TodoLogic.add("Call Sam", to: items)
        items = TodoLogic.add("Email Priya", to: items)
        checks.append(("to-do: add trims, ignores blanks and appends at the end", items.map(\.text) == ["Buy milk", "Call Sam", "Email Priya"]))
        items = TodoLogic.toggle(items[0].id, in: items)
        checks.append(("to-do: ticking leaves one fewer left", TodoLogic.left(items) == 2 && items[0].done))
        checks.append(("to-do: first unfinished skips ticked ones", TodoLogic.firstUnfinished(items, 3).map(\.text) == ["Call Sam", "Email Priya"]))
        items = TodoLogic.toggle(items[0].id, in: items)
        checks.append(("to-do: ticking again unticks", TodoLogic.left(items) == 3))
        items = TodoLogic.toggle(items[1].id, in: items)
        items = TodoLogic.clearFinished(items)
        checks.append(("to-do: clear finished keeps the rest in order", items.map(\.text) == ["Buy milk", "Email Priya"]))
        items = TodoLogic.remove(items[0].id, from: items)
        checks.append(("to-do: remove one", items.map(\.text) == ["Email Priya"]))

        let w = WaterDay(day: WaterLogic.dayKey(at(10, 9), calendar: cal), count: 3)
        checks.append(("water: same day keeps the count", WaterLogic.current(w, now: at(10, 23), calendar: cal).count == 3))
        checks.append(("water: a new day starts at zero", WaterLogic.current(w, now: at(11, 0, 1), calendar: cal).count == 0))
        checks.append(("water: add one", WaterLogic.add(w, now: at(10, 12), calendar: cal).count == 4))
        checks.append(("water: add on a new day starts from one", WaterLogic.add(w, now: at(11, 8), calendar: cal).count == 1))
        checks.append(("water: take one back never goes below zero", WaterLogic.remove(WaterDay(day: w.day, count: 0), now: at(10, 12), calendar: cal).count == 0 && WaterLogic.remove(w, now: at(10, 12), calendar: cal).count == 2))
        checks.append(("water: capped at the limit", WaterLogic.add(WaterDay(day: w.day, count: WaterLogic.limit), now: at(10, 12), calendar: cal).count == WaterLogic.limit))

        checks.append(("countdown: days to a later date", CountdownLogic.days(to: at(17, 0), from: now, calendar: cal) == 7))
        checks.append(("countdown: same day is zero whatever the hour", CountdownLogic.days(to: at(10, 0), from: now, calendar: cal) == 0))
        checks.append(("countdown: a date in the past is negative", CountdownLogic.days(to: at(8, 15), from: now, calendar: cal) == -2))
        checks.append(("countdown: wording", CountdownLogic.words(days: 1) == "1 day left" && CountdownLogic.words(days: 0) == "Today" && CountdownLogic.words(days: -3) == "3 days ago"))
        return checks
    }
}

// ═══ Pure logic ═════════════════════════════════════════════════════════════

/// A calendar event reduced to what the widgets show, so the logic can be checked without EventKit.
struct EventInfo: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    let url: URL?
    let location: String
    let notes: String
    /// The calendar's colour, for a small dot.
    let colour: NSColor?
}

enum EventLogic {
    /// Events still to come or under way, soonest first. All-day events are left out: they are not "next".
    static func upcoming(_ events: [EventInfo], now: Date) -> [EventInfo] {
        events.filter { !$0.allDay && $0.end > now }.sorted { ($0.start, $0.title) < ($1.start, $1.title) }
    }

    /// Of an already filtered list, those that start (or are under way) today.
    static func leftToday(_ events: [EventInfo], now: Date, calendar: Calendar) -> [EventInfo] {
        events.filter { calendar.isDate($0.start, inSameDayAs: now) || $0.start <= now }
    }

    /// 24-hour "H:mm", like the examples in the design ("10:30"), in the calendar's time zone.
    static func time(_ d: Date, calendar: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "H:mm"
        return f.string(from: d)
    }

    /// "10:30 – 11:15" with an en dash, as in the reference.
    static func range(_ e: EventInfo, calendar: Calendar) -> String { "\(time(e.start, calendar: calendar)) – \(time(e.end, calendar: calendar))" }

    /// "8m", "2h", "2h 5m" to go until `start`; "now" once under way; nil when it is not today.
    static func togo(_ e: EventInfo, now: Date, calendar: Calendar) -> String? {
        if e.start <= now { return "now" }
        guard calendar.isDate(e.start, inSameDayAs: now) else { return nil }
        let m = Int((e.start.timeIntervalSince(now) / 60).rounded(.up))
        if m < 60 { return "\(max(1, m))m" }
        return m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m"
    }

    static func relative(minutes: Int) -> String {
        if minutes < 60 { return "in \(max(1, minutes)) min" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "in \(h) h" : "in \(h) h \(m) min"
    }

    /// "10:30 - 11:15 · in 8 min", "10:00 - 11:00 · now", or "Tomorrow 9:00 - 10:00" for a later day.
    static func summary(_ e: EventInfo, now: Date, calendar: Calendar) -> String {
        let range = "\(time(e.start, calendar: calendar)) - \(time(e.end, calendar: calendar))"
        if !calendar.isDate(e.start, inSameDayAs: now) && e.start > now {
            return "\(dayName(e.start, now: now, calendar: calendar)) \(range)"
        }
        if e.start <= now { return range + " · now" }
        let minutes = Int((e.start.timeIntervalSince(now) / 60).rounded(.up))
        return range + " · " + relative(minutes: minutes)
    }

    static func dayName(_ d: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(d, inSameDayAs: now) { return "Today" }
        if let t = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(d, inSameDayAs: t) { return "Tomorrow" }
        let f = DateFormatter()
        f.calendar = calendar; f.timeZone = calendar.timeZone
        f.dateFormat = "EEE d MMM"
        return f.string(from: d)
    }

    /// A video-call link: the event's own URL, or one inside its location or notes. Only the three services named
    /// in the design count, so an ordinary link in the notes does not get a video button.
    static func meetingLink(url: URL?, location: String, notes: String) -> URL? {
        func isMeeting(_ u: URL) -> Bool {
            if let scheme = u.scheme?.lowercased(), ["facetime", "zoommtg", "zoomus", "msteams"].contains(scheme) { return true }
            guard let host = u.host?.lowercased() else { return false }
            return ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "facetime.apple.com"].contains { host == $0 || host.hasSuffix("." + $0) }
        }
        if let url, isMeeting(url) { return url }
        for text in [location, notes] {
            for word in text.split(whereSeparator: { $0.isWhitespace || $0 == "<" || $0 == ">" || $0 == "\"" }) {
                var s = String(word)
                while let last = s.last, ".,;)".contains(last) { s.removeLast() }
                if ["http", "facetime", "zoommtg", "msteams"].contains(where: { s.lowercased().hasPrefix($0) }), let u = URL(string: s), isMeeting(u) { return u }
            }
        }
        return nil
    }
}

/// A reminder reduced to what the widgets show.
struct ReminderInfo: Identifiable, Equatable {
    let id: String
    let title: String
    let due: Date?
    /// False when the reminder has a day but no time.
    let hasTime: Bool
    /// The colour of the reminder's list, and whether it is marked high priority (the "!").
    var colour: NSColor? = nil
    var urgent = false
}

enum ReminderBucket: Int { case overdue = 0, today, later, undated }

enum ReminderLogic {
    static func bucket(_ r: ReminderInfo, now: Date, calendar: Calendar) -> ReminderBucket {
        guard let due = r.due else { return .undated }
        if r.hasTime {
            if due < now { return .overdue }
        } else if calendar.startOfDay(for: due) < calendar.startOfDay(for: now) {
            return .overdue
        }
        return calendar.isDate(due, inSameDayAs: now) ? .today : .later
    }

    /// Overdue first, then today, later, and the ones with no date last; within each, by due time.
    static func sorted(_ list: [ReminderInfo], now: Date, calendar: Calendar) -> [ReminderInfo] {
        list.sorted {
            let a = bucket($0, now: now, calendar: calendar).rawValue, b = bucket($1, now: now, calendar: calendar).rawValue
            if a != b { return a < b }
            if let x = $0.due, let y = $1.due, x != y { return x < y }
            return $0.title < $1.title
        }
    }

    static func dueCount(_ list: [ReminderInfo], now: Date, calendar: Calendar) -> Int {
        list.filter { let b = bucket($0, now: now, calendar: calendar); return b == .overdue || b == .today }.count
    }

    /// The text at the right of a row: "22:24", "Today", "Tomorrow", a date, or "Overdue" (flagged so it is orange).
    static func label(_ r: ReminderInfo, now: Date, calendar: Calendar) -> (text: String, overdue: Bool)? {
        guard let due = r.due else { return nil }
        switch bucket(r, now: now, calendar: calendar) {
        case .overdue: return ("Overdue", true)
        case .today: return (r.hasTime ? EventLogic.time(due, calendar: calendar) : "Today", false)
        case .later, .undated: return (EventLogic.dayName(due, now: now, calendar: calendar), false)
        }
    }
}

struct TodoItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String
    var done = false
}

enum TodoLogic {
    /// New items go at the end of the list; blank ones are ignored.
    static func add(_ text: String, to items: [TodoItem]) -> [TodoItem] {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? items : items + [TodoItem(text: t)]
    }
    static func toggle(_ id: UUID, in items: [TodoItem]) -> [TodoItem] {
        items.map { var i = $0; if i.id == id { i.done.toggle() }; return i }
    }
    static func remove(_ id: UUID, from items: [TodoItem]) -> [TodoItem] { items.filter { $0.id != id } }
    static func clearFinished(_ items: [TodoItem]) -> [TodoItem] { items.filter { !$0.done } }
    static func left(_ items: [TodoItem]) -> Int { items.filter { !$0.done }.count }
    static func firstUnfinished(_ items: [TodoItem], _ n: Int) -> [TodoItem] { Array(items.filter { !$0.done }.prefix(n)) }
}

/// Glasses drunk on one day.
struct WaterDay: Codable, Equatable {
    var day: String
    var count: Int
}

enum WaterLogic {
    static let goal = 8
    static let limit = 20

    static func dayKey(_ d: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    /// The count for today: a count saved on an earlier day no longer applies.
    static func current(_ w: WaterDay, now: Date, calendar: Calendar) -> WaterDay {
        let key = dayKey(now, calendar: calendar)
        return w.day == key ? w : WaterDay(day: key, count: 0)
    }
    static func add(_ w: WaterDay, now: Date, calendar: Calendar) -> WaterDay {
        var c = current(w, now: now, calendar: calendar); c.count = min(limit, c.count + 1); return c
    }
    static func remove(_ w: WaterDay, now: Date, calendar: Calendar) -> WaterDay {
        var c = current(w, now: now, calendar: calendar); c.count = max(0, c.count - 1); return c
    }
}

enum CountdownLogic {
    /// Whole calendar days from `now`'s day to `target`'s day (negative once it has passed).
    static func days(to target: Date, from now: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: target)).day ?? 0
    }
    static func words(days: Int) -> String {
        if days == 0 { return "Today" }
        if days == 1 { return "1 day left" }
        if days > 1 { return "\(days) days left" }
        return days == -1 ? "1 day ago" : "\(-days) days ago"
    }
}

struct CountdownSetting: Codable, Equatable {
    var name = ""
    var date: Date?
}

// ═══ Calendar and reminders (EventKit) ═════════════════════════════════════

/// Reads the calendar and reminders through macOS. Access is only asked for when the owner clicks "Allow…" on a
/// widget, never at launch: just looking at the current status does not show a prompt.
final class ProdCalendar: ObservableObject {
    static let shared = ProdCalendar()
    enum Access { case unknown, needed, denied, granted }

    private let store = EKEventStore()
    @Published var eventAccess = ProdCalendar.status(.event)
    @Published var reminderAccess = ProdCalendar.status(.reminder)
    /// Today's and tomorrow's events, soonest first.
    @Published var events: [EventInfo] = []
    @Published var reminders: [ReminderInfo] = []
    /// Reminders just ticked off, kept on screen for a moment so the tick is seen.
    @Published var completing: Set<String> = []
    private var timer: Timer?
    private var started = false

    private init() {}

    private static func status(_ type: EKEntityType) -> Access {
        switch EKEventStore.authorizationStatus(for: type) {
        case .fullAccess: return .granted
        case .notDetermined: return .needed
        default: return .denied
        }
    }

    /// Called when a widget appears: starts listening and refreshing, but only for what is already allowed.
    func start() {
        eventAccess = ProdCalendar.status(.event)
        reminderAccess = ProdCalendar.status(.reminder)
        guard !started else { refresh(); return }
        started = true
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in self?.refresh() }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 5
        refresh()
    }

    func requestEvents() {
        store.requestFullAccessToEvents { [weak self] _, _ in
            DispatchQueue.main.async { self?.eventAccess = ProdCalendar.status(.event); self?.refresh() }
        }
    }

    func requestReminders() {
        store.requestFullAccessToReminders { [weak self] _, _ in
            DispatchQueue.main.async { self?.reminderAccess = ProdCalendar.status(.reminder); self?.refresh() }
        }
    }

    static func openPrivacySettings(_ pane: String) {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(u) }
    }

    func refresh() {
        if eventAccess == .granted {
            let cal = Calendar.current
            let start = cal.startOfDay(for: Date())
            let end = cal.date(byAdding: .day, value: 2, to: start) ?? start.addingTimeInterval(172_800)
            let found = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            events = found.sorted { $0.startDate < $1.startDate }.map {
                EventInfo(id: ($0.eventIdentifier ?? UUID().uuidString) + "\($0.startDate.timeIntervalSince1970)", title: $0.title ?? "Event",
                          start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay, url: $0.url, location: $0.location ?? "", notes: $0.notes ?? "",
                          colour: $0.calendar?.color)
            }
        } else {
            events = []
        }
        if reminderAccess == .granted {
            let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
            store.fetchReminders(matching: predicate) { [weak self] found in
                let cal = Calendar.current
                let list: [ReminderInfo] = (found ?? []).map { r in
                    let comps = r.dueDateComponents
                    return ReminderInfo(id: r.calendarItemIdentifier, title: r.title ?? "Reminder", due: comps.flatMap { cal.date(from: $0) }, hasTime: comps?.hour != nil,
                                        colour: r.calendar?.color, urgent: (1...4).contains(r.priority))
                }
                DispatchQueue.main.async { self?.reminders = list }
            }
        } else {
            reminders = []
        }
    }

    /// Completes the reminder in the Reminders app.
    func complete(_ id: String) {
        guard let r = store.calendarItem(withIdentifier: id) as? EKReminder else { return }
        r.isCompleted = true
        try? store.save(r, commit: true)
        completing.insert(id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.completing.remove(id)
            self?.reminders.removeAll { $0.id == id }
        }
    }
}

/// What a calendar or reminders widget shows when it cannot read anything yet.
struct AccessPrompt: View {
    let access: ProdCalendar.Access
    let what: String
    let allow: () -> Void
    let pane: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(access == .denied ? "\(what) access is off" : "Show your \(what.lowercased())").font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Button(access == .denied ? "Open Settings…" : "Allow…") {
                if access == .denied { ProdCalendar.openPrivacySettings(pane) } else { allow() }
            }
            .buttonStyle(.link).font(.system(size: 11))
            .help(access == .denied ? "Turn it on in System Settings, Privacy & Security" : "macOS will ask once; nothing leaves this Mac")
        }
    }
}

/// Small coloured dot for a calendar.
private struct CalDot: View {
    let colour: NSColor?
    var size: CGFloat = 7
    var body: some View { Circle().fill(colour.map { Color(nsColor: $0) } ?? Color.accentColor).frame(width: size, height: size) }
}

/// A round checkbox that is ticked or not.
private struct RoundCheck: View {
    let on: Bool
    let tap: () -> Void
    var body: some View {
        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 14))
            .foregroundStyle(on ? Color.accentColor : Color.secondary)
            .contentShape(Circle()).onTapGesture(perform: tap)
    }
}

/// The small icon-and-number tile every widget uses on a vertical dock.
private struct CountTile: View {
    let symbol: String
    let text: String
    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: 16))
            Text(text).font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 3)
    }
}

// ═══ Note ═══════════════════════════════════════════════════════════════════

struct NoteTile: View {
    let compact: Bool
    @Environment(\.dockEdge) var dockEdge
    @ObservedObject var store = Store.shared
    @ViewState private var open = false

    private var lines: [String] {
        store.config.note.split(separator: "\n", omittingEmptySubsequences: true).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var body: some View {
        TileBox(active: open) {
            NoteFace(compact: compact, title: lines.first, body1: lines.dropFirst().prefix(2).joined(separator: "\n"), hint: "Click to write a note") { open = true }
        }
        .popTap($open)
        .help(lines.isEmpty ? "Click to write a note" : "Your note. Click to edit it")
        .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Note").font(.headline)
                TextEditor(text: Binding(get: { store.config.note }, set: { store.config.note = $0 }))
                    .font(.system(size: 13)).frame(width: 300, height: 190)
                    .scrollContentBackground(.hidden).padding(4)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                Text("Saved as you type, on this Mac only.").font(.caption).foregroundStyle(.secondary)
            }
            .padding(12)
        }
    }
}

// ═══ To-do list ════════════════════════════════════════════════════════════

final class TodoStore: ObservableObject {
    static let shared = TodoStore()
    private static let key = "prod.todo"
    @Published var items: [TodoItem] { didSet { save() } }
    /// Ticked items still shown for a moment before they leave the tile.
    @Published var lingering: Set<UUID> = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: TodoStore.key), let list = try? JSONDecoder().decode([TodoItem].self, from: data) { items = list } else { items = [] }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data, forKey: TodoStore.key) }
    }

    func add(_ text: String) { items = TodoLogic.add(text, to: items) }
    func remove(_ id: UUID) { items = TodoLogic.remove(id, from: items) }
    func clearFinished() { items = TodoLogic.clearFinished(items) }

    func toggle(_ id: UUID) {
        let wasDone = items.first { $0.id == id }?.done ?? false
        items = TodoLogic.toggle(id, in: items)
        if !wasDone {
            lingering.insert(id)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.lingering.remove(id) }
        }
    }
}

struct TodoTile: View {
    let compact: Bool
    @Environment(\.dockEdge) var dockEdge
    @ObservedObject var todo = TodoStore.shared
    @ViewState private var open = false
    @ViewState private var draft = ""

    private var shown: [TodoItem] { Array(todo.items.filter { !$0.done || todo.lingering.contains($0.id) }.prefix(3)) }

    var body: some View {
        TileBox(active: open) {
            if compact {
                CountTile(symbol: "checklist", text: "\(TodoLogic.left(todo.items))")
            } else if shown.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checklist").font(.system(size: 18)).foregroundStyle(.secondary)
                    Text(todo.items.isEmpty ? "Click to add a to-do" : "All done").font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(shown) { item in
                        HStack(spacing: 6) {
                            RoundCheck(on: item.done) { todo.toggle(item.id) }
                            Text(item.text).font(.system(size: 11.5)).lineLimit(1).strikethrough(item.done).foregroundStyle(item.done ? .secondary : .primary)
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .animation(.easeOut(duration: 0.15), value: shown)
            }
        }
        .popTap($open)
        .help("To-do list: \(TodoLogic.left(todo.items)) left. Click to see all of it")
        .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("To-do list").font(.headline)
                    Spacer()
                    Button("Clear finished") { todo.clearFinished() }.disabled(!todo.items.contains { $0.done })
                        .help("Remove the ticked items from the list")
                }
                TextField("Add an item", text: $draft).textFieldStyle(.roundedBorder)
                    .onSubmit { todo.add(draft); draft = "" }
                if todo.items.isEmpty { Text("Nothing here yet.").font(.caption).foregroundStyle(.secondary) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(todo.items) { item in
                            HStack(spacing: 8) {
                                RoundCheck(on: item.done) { todo.toggle(item.id) }
                                Text(item.text).font(.system(size: 12.5)).strikethrough(item.done).foregroundStyle(item.done ? .secondary : .primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Button { todo.remove(item.id) } label: { Image(systemName: "xmark").font(.system(size: 9)) }
                                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Remove this item")
                            }
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
            .padding(12).frame(width: 300)
        }
    }
}

// ═══ Next event ═════════════════════════════════════════════════════════════

/// Starts the calendar refresh when a widget appears and re-reads the clock so "in 8 min" stays right.
struct NextEventTile: View {
    let compact: Bool
    @Environment(\.dockEdge) var dockEdge
    @ObservedObject var cal = ProdCalendar.shared
    @ObservedObject var clock = Clock.shared
    @ViewState private var open = false

    var body: some View {
        let calendar = Calendar.current
        let upcoming = EventLogic.upcoming(cal.events, now: clock.now)
        let next = upcoming.first
        TileBox(active: open) {
            Scaled { u in
                if compact {
                    VStack(spacing: 2 * u) {
                        AppIcon.view(AppIcon.calendar, 52 * u)
                        Text(cal.eventAccess != .granted ? "Allow…" : next.map { $0.start <= clock.now ? "now" : EventLogic.time($0.start, calendar: calendar) } ?? "None")
                            .font(RefStyle.title(15, u)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(spacing: 14 * u) {
                        AppIcon.view(AppIcon.calendar, 62 * u)
                        if cal.eventAccess != .granted {
                            AccessPrompt(access: cal.eventAccess, what: "Calendar", allow: { cal.requestEvents() }, pane: "Privacy_Calendars")
                            Spacer(minLength: 0)
                        } else if let next {
                            VStack(alignment: .leading, spacing: 3 * u) {
                                Text(next.title).font(RefStyle.title(19, u)).lineLimit(1)
                                Text(EventLogic.range(next, calendar: calendar) + (EventLogic.togo(next, now: clock.now, calendar: calendar).map { "  " + $0 } ?? ""))
                                    .font(RefStyle.caption(15, u)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            if let link = EventLogic.meetingLink(url: next.url, location: next.location, notes: next.notes) {
                                RoundButton(symbol: "video.fill", diameter: 48 * u, glyph: 20 * u, fill: Color(red: 0.04, green: 0.45, blue: 0.95), foreground: .white) { NSWorkspace.shared.open(link) }
                                    .help("Join the video call")
                            }
                        } else {
                            Text("Nothing more today or tomorrow").font(RefStyle.title(16, u)).foregroundStyle(.secondary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 22 * u)
                }
            }
        }
        .popTap($open)
        .onAppear { cal.start() }
        .help(next.map { "\($0.title), \(EventLogic.summary($0, now: clock.now, calendar: calendar)). Click for the rest of today and tomorrow" } ?? "Next calendar event")
        .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) {
            EventListPopover(title: "Coming up")
        }
    }
}

/// The list of events left today and tomorrow, shared by the next-event and agenda widgets.
struct EventListPopover: View {
    let title: String
    @ObservedObject var cal = ProdCalendar.shared
    @ObservedObject var clock = Clock.shared

    var body: some View {
        let calendar = Calendar.current
        let list = EventLogic.upcoming(cal.events, now: clock.now)
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            if cal.eventAccess != .granted {
                AccessPrompt(access: cal.eventAccess, what: "Calendar", allow: { cal.requestEvents() }, pane: "Privacy_Calendars")
            } else if list.isEmpty {
                Text("Nothing more today or tomorrow.").font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(list) { e in
                            HStack(spacing: 8) {
                                CalDot(colour: e.colour)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(e.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                                    Text(EventLogic.summary(e, now: clock.now, calendar: calendar)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                if let link = EventLogic.meetingLink(url: e.url, location: e.location, notes: e.notes) {
                                    Button { NSWorkspace.shared.open(link) } label: { Image(systemName: "video.fill").font(.system(size: 11)) }
                                        .buttonStyle(.plain).help("Join the video call")
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: 300)
            }
        }
        .padding(12).frame(width: 300)
    }
}

// ═══ Agenda ═════════════════════════════════════════════════════════════════

struct AgendaTile: View {
    let compact: Bool
    @Environment(\.dockEdge) var dockEdge
    @ObservedObject var cal = ProdCalendar.shared
    @ObservedObject var clock = Clock.shared
    @ViewState private var open = false

    var body: some View {
        let calendar = Calendar.current
        let left = EventLogic.leftToday(EventLogic.upcoming(cal.events, now: clock.now), now: clock.now, calendar: calendar)
        TileBox(active: open) {
            Scaled { u in
                if compact {
                    VStack(spacing: 2 * u) {
                        AppIcon.view(AppIcon.calendar, 52 * u)
                        Text(cal.eventAccess == .granted ? "\(left.count)" : "Allow…").font(RefStyle.numeral(18, u)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(spacing: 14 * u) {
                        AppIcon.view(AppIcon.calendar, 62 * u)
                        if cal.eventAccess != .granted {
                            AccessPrompt(access: cal.eventAccess, what: "Calendar", allow: { cal.requestEvents() }, pane: "Privacy_Calendars")
                            Spacer(minLength: 0)
                        } else {
                            VStack(alignment: .leading, spacing: 4 * u) {
                                Text("Today").font(RefStyle.caption(17, u)).foregroundStyle(.secondary)
                                if left.isEmpty {
                                    Text("Nothing more today").font(RefStyle.title(16, u))
                                }
                                ForEach(Array(left.prefix(2))) { e in
                                    HStack(spacing: 8 * u) {
                                        CalDot(colour: e.colour, size: 8 * u)
                                        Text(e.title).font(.system(size: RefStyle.size(17.5, u), weight: .medium)).lineLimit(1)
                                        Spacer(minLength: 6 * u)
                                        Text(EventLogic.time(e.start, calendar: calendar)).font(RefStyle.caption(16, u)).monospacedDigit().foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 22 * u)
                }
            }
        }
        .popTap($open)
        .onAppear { cal.start() }
        .help(cal.eventAccess == .granted ? "\(left.count) event\(left.count == 1 ? "" : "s") left today. Click for the list" : "Calendar access is needed")
        .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) { EventListPopover(title: "Agenda") }
    }
}

/// A tile inside the tile: the day number over the month, then the next two events with a "+N" for more.
struct DateEventsTile: View {
    let compact: Bool
    @Environment(\.dockEdge) var dockEdge
    @ObservedObject var cal = ProdCalendar.shared
    @ObservedObject var clock = Clock.shared
    @ViewState private var open = false

    var body: some View {
        let calendar = Calendar.current
        let list = EventLogic.upcoming(cal.events, now: clock.now)
        TileBox(active: open) {
            Scaled { u in
                let day = VStack(spacing: 0) {
                    Text(clock.now.formatted(.dateTime.day())).font(RefStyle.numeral(compact ? 24 : 38, u)).monospacedDigit().lineLimit(1)
                    Text(clock.now.formatted(.dateTime.month(.abbreviated))).font(RefStyle.caption(compact ? 12 : 15, u)).foregroundStyle(.secondary)
                }
                if compact {
                    day.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(spacing: 12 * u) {
                        day.frame(width: 78 * u).frame(maxHeight: .infinity)
                            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12 * u, style: .continuous))
                        if cal.eventAccess != .granted {
                            AccessPrompt(access: cal.eventAccess, what: "Calendar", allow: { cal.requestEvents() }, pane: "Privacy_Calendars")
                            Spacer(minLength: 0)
                        } else if list.isEmpty {
                            Text("Nothing more today").font(RefStyle.title(16, u)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            VStack(alignment: .leading, spacing: 5 * u) {
                                ForEach(Array(list.prefix(2))) { e in
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(e.title).font(RefStyle.title(16.5, u)).foregroundStyle(e.colour.map { Color(nsColor: $0) } ?? Color.accentColor).lineLimit(1)
                                        Text(EventLogic.range(e, calendar: calendar)).font(RefStyle.caption(15, u)).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.vertical, 10 * u).padding(.horizontal, 10 * u)
                    .overlay(alignment: .bottomTrailing) {
                        if list.count > 2 {
                            Text("+\(list.count - 2)").font(RefStyle.title(13, u)).foregroundStyle(.secondary)
                                .padding(.horizontal, 9 * u).padding(.vertical, 3 * u).background(Color.primary.opacity(0.1), in: Capsule()).padding(8 * u)
                        }
                    }
                }
            }
        }
        .popTap($open)
        .onAppear { cal.start() }
        .help("\(list.count) event\(list.count == 1 ? "" : "s") coming up. Click for the list")
        .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) { EventListPopover(title: "Coming up") }
    }
}

// ═══ Reminders ══════════════════════════════════════════════════════════════

struct RemindersTile: View {
    let compact: Bool
    @Environment(\.dockEdge) var dockEdge
    @ObservedObject var cal = ProdCalendar.shared
    @ObservedObject var clock = Clock.shared
    @ViewState private var open = false

    var body: some View {
        let calendar = Calendar.current
        let sorted = ReminderLogic.sorted(cal.reminders, now: clock.now, calendar: calendar)
        TileBox(active: open) {
            if cal.reminderAccess != .granted {
                if compact { CountTile(symbol: "list.bullet.circle", text: "Allow…") } else {
                    HStack(spacing: 8) {
                        Image(systemName: "list.bullet.circle").font(.system(size: 18)).foregroundStyle(.secondary).frame(width: 24)
                        AccessPrompt(access: cal.reminderAccess, what: "Reminders", allow: { cal.requestReminders() }, pane: "Privacy_Reminders")
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                }
            } else if compact {
                CountTile(symbol: "list.bullet.circle", text: "\(ReminderLogic.dueCount(sorted, now: clock.now, calendar: calendar))")
            } else if sorted.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "list.bullet.circle").font(.system(size: 18)).foregroundStyle(.secondary)
                    Text("No reminders left").font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
            } else {
                Scaled { u in
                    VStack(alignment: .leading, spacing: 5 * u) {
                        ForEach(Array(sorted.prefix(3))) { r in ReminderRow(r: r, size: RefStyle.size(17, u)) }
                    }
                    .padding(.horizontal, 14 * u).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .popTap($open)
        .onAppear { cal.start() }
        .help("Reminders due today or overdue: \(ReminderLogic.dueCount(sorted, now: clock.now, calendar: calendar)). Click for the full list")
        .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Reminders").font(.headline)
                if cal.reminderAccess != .granted {
                    AccessPrompt(access: cal.reminderAccess, what: "Reminders", allow: { cal.requestReminders() }, pane: "Privacy_Reminders")
                } else if sorted.isEmpty {
                    Text("Nothing left to do.").font(.caption).foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) { ForEach(sorted) { r in ReminderRow(r: r, size: 12.5) } }
                    }
                    .frame(maxHeight: 300)
                }
            }
            .padding(12).frame(width: 300)
        }
    }
}

/// One reminder: round checkbox, title and when it is due.
private struct ReminderRow: View {
    let r: ReminderInfo
    let size: CGFloat
    @ObservedObject var cal = ProdCalendar.shared
    @ObservedObject var clock = Clock.shared

    var body: some View {
        let label = ReminderLogic.label(r, now: clock.now, calendar: .current)
        let done = cal.completing.contains(r.id)
        let ring = r.colour.map { Color(nsColor: $0) } ?? Color.accentColor
        HStack(spacing: size * 0.4) {
            Group {
                if done { Image(systemName: "checkmark.circle.fill").resizable().foregroundStyle(ring) } else { Circle().strokeBorder(ring, lineWidth: max(1.5, size * 0.11)) }
            }
            .frame(width: size, height: size).contentShape(Circle()).onTapGesture { cal.complete(r.id) }.help("Mark as done in Reminders")
            Text(r.title).font(.system(size: size, weight: .medium)).lineLimit(1).strikethrough(done).foregroundStyle(done ? .secondary : .primary)
            if r.urgent { Text("!").font(.system(size: size, weight: .bold)).foregroundStyle(.red) }
            Spacer(minLength: 4)
            if let label {
                Text(label.text).font(.system(size: size * 0.92, weight: label.overdue ? .semibold : .regular)).monospacedDigit().lineLimit(1).foregroundStyle(label.overdue ? Color.orange : Color.secondary)
            }
        }
    }
}

// ═══ Drink water ════════════════════════════════════════════════════════════

final class WaterStore: ObservableObject {
    static let shared = WaterStore()
    private static let key = "prod.water"
    @Published private var saved: WaterDay

    private init() {
        if let data = UserDefaults.standard.data(forKey: WaterStore.key), let w = try? JSONDecoder().decode(WaterDay.self, from: data) { saved = w } else { saved = WaterDay(day: "", count: 0) }
    }

    func count(now: Date) -> Int { WaterLogic.current(saved, now: now, calendar: .current).count }
    func add() { set(WaterLogic.add(saved, now: Date(), calendar: .current)) }
    func takeBack() { set(WaterLogic.remove(saved, now: Date(), calendar: .current)) }
    func reset() { set(WaterDay(day: WaterLogic.dayKey(Date(), calendar: .current), count: 0)) }

    private func set(_ w: WaterDay) {
        saved = w
        if let data = try? JSONEncoder().encode(w) { UserDefaults.standard.set(data, forKey: WaterStore.key) }
    }
}

struct WaterTile: View {
    let compact: Bool
    @ObservedObject var water = WaterStore.shared
    @ObservedObject var clock = Clock.shared  // so the count goes back to zero at midnight

    var body: some View {
        let n = water.count(now: clock.now)
        TileBox {
            if compact {
                CountTile(symbol: n >= WaterLogic.goal ? "drop.fill" : "drop", text: "\(n)/\(WaterLogic.goal)")
            } else {
                HStack(spacing: 8) {
                    VStack(spacing: 3) {
                        ForEach(0..<2, id: \.self) { row in
                            HStack(spacing: 3) {
                                ForEach(0..<(WaterLogic.goal / 2), id: \.self) { col in
                                    let i = row * (WaterLogic.goal / 2) + col
                                    Image(systemName: i < n ? "drop.fill" : "drop").font(.system(size: 11))
                                        .foregroundStyle(i < n ? Color.cyan : Color.secondary.opacity(0.6))
                                }
                            }
                        }
                    }
                    Text("\(n)/\(WaterLogic.goal)").font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { water.add() }
        .contextMenu {
            Button("Take one back") { water.takeBack() }.disabled(n == 0)
            Button("Reset today") { water.reset() }.disabled(n == 0)
        }
        .help("\(n) of \(WaterLogic.goal) glasses today. Click to add one; right-click to take one back or reset")
    }
}

// ═══ Countdown ══════════════════════════════════════════════════════════════

struct CountdownTile: View {
    let compact: Bool
    @Environment(\.dockEdge) var dockEdge
    @ObservedObject var clock = Clock.shared
    @ViewState private var open = false
    @ViewState private var setting = CountdownTile.load()

    private static let key = "prod.countdown"
    private static func load() -> CountdownSetting {
        if let data = UserDefaults.standard.data(forKey: key), let s = try? JSONDecoder().decode(CountdownSetting.self, from: data) { return s }
        return CountdownSetting()
    }
    private func save() {
        if let data = try? JSONEncoder().encode(setting) { UserDefaults.standard.set(data, forKey: CountdownTile.key) }
    }

    var body: some View {
        let days = setting.date.map { CountdownLogic.days(to: $0, from: clock.now, calendar: .current) }
        TileBox(active: open) {
            if compact {
                CountTile(symbol: "hourglass", text: days.map { "\($0)" } ?? "Set")
            } else if let days {
                HStack(spacing: 8) {
                    Text("\(abs(days))").font(.system(size: 24, weight: .bold, design: .rounded)).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(setting.name.isEmpty ? "Countdown" : setting.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text(days == 0 ? "Today" : days > 0 ? (days == 1 ? "day left" : "days left") : (days == -1 ? "day ago" : "days ago")).font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "hourglass").font(.system(size: 18)).foregroundStyle(.secondary)
                    Text("Click to set a date").font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
            }
        }
        .popTap($open)
        .help(days.map { "\(setting.name.isEmpty ? "Countdown" : setting.name): \(CountdownLogic.words(days: $0)). Click to change" } ?? "Click to set a date to count down to")
        .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Countdown").font(.headline)
                TextField("Name, for example Exam", text: Binding(get: { setting.name }, set: { setting.name = $0; save() })).textFieldStyle(.roundedBorder)
                DatePicker("Date", selection: Binding(get: { setting.date ?? Date() }, set: { setting.date = $0; save() }), displayedComponents: .date)
                if setting.date == nil { Text("Pick a date to start counting.").font(.caption).foregroundStyle(.secondary) }
                Button("Clear") { setting = CountdownSetting(); save() }.disabled(setting.date == nil && setting.name.isEmpty)
            }
            .padding(12).frame(width: 260)
        }
    }
}
