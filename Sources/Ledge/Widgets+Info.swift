import AppKit
import Contacts
import SwiftUI

/// Widgets about your mail, notes and people, plus the shared pieces the reference look is built from.
/// Mail and Notes are read with AppleScript off the main thread, only when the app is already running, and only
/// after the owner has clicked (or has used the widget before). Message bodies are never read. Contacts are read
/// with CNContactStore; access is asked for on a click.
enum InfoWidgets {
    static let defs: [WidgetDef] = [
        WidgetDef("mailCount", "Mail count", "Productivity", "envelope.badge", span: 3.6) { compact in MailCountTile(compact: compact) },
        WidgetDef("latestMail", "Latest mail", "Productivity", "envelope", span: 4.4) { compact in LatestMailTile(compact: compact) },
        WidgetDef("latestNote", "Latest note (from Notes)", "Productivity", "note.text", span: 3.7) { compact in LatestNoteTile(compact: compact) },
        WidgetDef("launcher", "Launcher button", "Apps & Files", "square.grid.2x2") { _ in AppsFolderTile(glyph: true) },
        WidgetDef("contact", "Contact", "People", "person.crop.circle", span: 3.3) { compact in ContactTile(compact: compact) },
        WidgetDef("faces", "Favourite faces", "People", "person.2.circle", span: 2.7) { compact in FacesTile(compact: compact) },
    ]

    /// Checks of the pure logic in this file, for `--self-test`.
    static func selfChecks() -> [(String, Bool)] {
        var c: [(String, Bool)] = []
        let p = PersonInfo(id: "1", name: "Sam", phone: "(555) 010-2030", email: "sam@example.com", image: nil)
        c.append(("people: tel link keeps digits", PersonAction.call.url(for: p)?.absoluteString == "tel:5550102030"))
        c.append(("people: facetime and sms links", PersonAction.video.url(for: p)?.absoluteString == "facetime:5550102030" && PersonAction.voice.url(for: p)?.absoluteString == "facetime-audio:5550102030" && PersonAction.message.url(for: p)?.absoluteString == "sms:5550102030"))
        let e = PersonInfo(id: "2", name: "Al", phone: nil, email: "al@example.com", image: nil)
        c.append(("people: no number falls back to email for facetime only", PersonAction.video.url(for: e)?.absoluteString == "facetime:al@example.com" && PersonAction.call.url(for: e) == nil))
        c.append(("mail: reply is parsed", MailInfo.parse("12\tAlex Morgan\tKickoff\t3")?.today == 3 && MailInfo.parse("12\tAlex Morgan\tKickoff\t3")?.sender == "Alex Morgan"))
        c.append(("mail: a bad reply is nil", MailInfo.parse("oops") == nil))
        c.append(("notes: the title line is dropped from the body", NoteInfo.parse("Meeting notes\tMeeting notes\nDiscuss launch\ntimeline")?.body == "Discuss launch\ntimeline"))
        c.append(("mail: caption", MailInfo(unread: 12, sender: "", subject: "", today: 3).caption == "Unread · +3 today" && MailInfo(unread: 1, sender: "", subject: "", today: 0).caption == "Unread"))
        return c
    }
}

// ═══ Shared look ═══════════════════════════════════════════════════════════

/// Gives its content a scale: 1 at the reference's tile height (105 px), so sizes can be written as in the picture.
struct Scaled<C: View>: View {
    @ViewBuilder var content: (CGFloat) -> C
    var body: some View {
        GeometryReader { g in
            content(max(0.4, g.size.height / 105)).frame(width: g.size.width, height: g.size.height)
        }
    }
}

enum RefStyle {
    /// A font size from the reference (in its pixels), never too small to read.
    static func size(_ px: CGFloat, _ u: CGFloat) -> CGFloat { max(8, px * u) }
    static func title(_ px: CGFloat, _ u: CGFloat) -> Font { .system(size: size(px, u), weight: .semibold) }
    static func caption(_ px: CGFloat, _ u: CGFloat) -> Font { .system(size: size(px, u)) }
    static func numeral(_ px: CGFloat, _ u: CGFloat) -> Font { .system(size: size(px, u), weight: .bold, design: .rounded) }
}

/// Real app icons, looked up once.
enum AppIcon {
    private static var cache: [String: NSImage] = [:]
    static func image(_ bundle: String) -> NSImage {
        if let i = cache[bundle] { return i }
        var img = NSImage(size: NSSize(width: 64, height: 64))
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) { img = NSWorkspace.shared.icon(forFile: url.path) }
        cache[bundle] = img
        return img
    }
    static func view(_ bundle: String, _ side: CGFloat) -> some View {
        Image(nsImage: image(bundle)).resizable().aspectRatio(contentMode: .fit).frame(width: side, height: side)
    }
    static let mail = "com.apple.mail", notes = "com.apple.Notes", calendar = "com.apple.iCal"
}

/// A round button with a glyph, as in the reference.
struct RoundButton: View {
    let symbol: String
    let diameter: CGFloat
    var glyph: CGFloat? = nil
    var fill: Color = Color.white.opacity(0.16)
    var foreground: Color = .primary
    var enabled = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: glyph ?? diameter * 0.42, weight: .semibold)).foregroundStyle(foreground)
                .frame(width: diameter, height: diameter).background(fill, in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.5)
    }
}

// ═══ Running AppleScript ═══════════════════════════════════════════════════

enum Osa {
    /// Runs a script with /usr/bin/osascript on a background queue and hands back its output (nil on any failure).
    static func run(_ source: String, timeout: TimeInterval = 25, _ done: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", source]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = Pipe()
            do { try p.run() } catch { DispatchQueue.main.async { done(nil) }; return }
            let kill = DispatchWorkItem { if p.isRunning { p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            kill.cancel()
            let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .newlines)
            DispatchQueue.main.async { done(p.terminationStatus == 0 ? text : nil) }
        }
    }

    static func isRunning(_ bundle: String) -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty }

    static func launch(_ bundle: String) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = false
            NSWorkspace.shared.openApplication(at: url, configuration: cfg)
        }
    }

    static func openAutomationSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") { NSWorkspace.shared.open(u) }
    }
}

/// What a Mail or Notes widget is able to show right now.
enum AppFeed { case closed, needsClick, loading, ready, denied }

// ═══ Mail ══════════════════════════════════════════════════════════════════

struct MailInfo: Equatable {
    var unread: Int
    var sender: String
    var subject: String
    var today: Int

    var caption: String { today > 0 ? "Unread · +\(today) today" : "Unread" }

    /// "unread TAB sender TAB subject TAB today": counts, sender and subject only, never a body.
    static func parse(_ text: String) -> MailInfo? {
        let f = text.components(separatedBy: "\t")
        guard f.count >= 4, let u = Int(f[0]), let t = Int(f[3]) else { return nil }
        return MailInfo(unread: u, sender: f[1], subject: f[2], today: t)
    }
}

final class MailStore: ObservableObject {
    static let shared = MailStore()
    static let usedKey = "info.mail.used"
    @Published var feed: AppFeed = .closed
    @Published var info: MailInfo?
    private var timer: Timer?
    private var busy = false

    private var used: Bool { UserDefaults.standard.bool(forKey: MailStore.usedKey) }

    private static let script = """
    tell application "Mail"
      set u to unread count of inbox
      set s to ""
      set subj to ""
      set t to 0
      if u > 0 then
        set d0 to current date
        set time of d0 to 0
        set m to item 1 of (messages of inbox whose read status is false)
        try
          set s to extract name from sender of m
        end try
        if s is "" then set s to sender of m
        set subj to subject of m
        set t to count of (messages of inbox whose read status is false and date received is greater than or equal to d0)
      end if
      return (u as string) & tab & s & tab & subj & tab & (t as string)
    end tell
    """

    /// Called when a widget appears: looks at what is possible without asking for anything.
    func start() {
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 90, repeats: true) { [weak self] _ in self?.refresh(userInitiated: false) }
            timer?.tolerance = 10
        }
        refresh(userInitiated: false)
    }

    func refresh(userInitiated: Bool) {
        guard Osa.isRunning(AppIcon.mail) else { feed = .closed; return }
        guard used || userInitiated else { feed = .needsClick; return }
        guard !busy else { return }
        busy = true
        if info == nil { feed = .loading }
        Osa.run(MailStore.script) { [weak self] out in
            guard let self else { return }
            self.busy = false
            if let out, let i = MailInfo.parse(out) {
                UserDefaults.standard.set(true, forKey: MailStore.usedKey)
                self.info = i
                self.feed = .ready
            } else {
                self.feed = self.info == nil ? .denied : .ready
            }
        }
    }

    /// A click on the widget: open Mail, allow it, or open the Mail app.
    func tap() {
        switch feed {
        case .closed:
            UserDefaults.standard.set(true, forKey: MailStore.usedKey)
            Osa.launch(AppIcon.mail)
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.refresh(userInitiated: true) }
        case .needsClick: refresh(userInitiated: true)
        case .denied: Osa.openAutomationSettings()
        default: openMail()
        }
    }

    func openMail() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: AppIcon.mail) { NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) }
    }

    func compose() {
        if let u = URL(string: "mailto:") { NSWorkspace.shared.open(u) }
    }

    /// The line shown instead of data when there is none.
    var hint: String {
        switch feed {
        case .closed: return "Open Mail"
        case .needsClick: return "Allow Mail"
        case .loading: return "Reading…"
        case .denied: return "Mail not allowed"
        case .ready: return ""
        }
    }
}

struct MailCountTile: View {
    let compact: Bool
    @ObservedObject var mail = MailStore.shared

    var body: some View {
        TileBox {
            Scaled { u in
                if compact {
                    VStack(spacing: 2 * u) {
                        AppIcon.view(AppIcon.mail, 56 * u)
                        Text(mail.feed == .ready ? "\(mail.info?.unread ?? 0)" : "·").font(RefStyle.numeral(22, u)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(spacing: 14 * u) {
                        AppIcon.view(AppIcon.mail, 62 * u)
                        if mail.feed == .ready, let i = mail.info {
                            VStack(alignment: .leading, spacing: 0) {
                                Text("\(i.unread)").font(RefStyle.numeral(38, u)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                                Text(i.caption).font(RefStyle.caption(15, u)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Text(mail.hint).font(RefStyle.title(18, u)).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        RoundButton(symbol: "square.and.pencil", diameter: 62 * u, glyph: 26 * u) { mail.compose() }.help("New message")
                    }
                    .padding(.horizontal, 24 * u)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { mail.tap() }
        .onAppear { mail.start() }
        .help(mail.feed == .ready ? "\(mail.info?.unread ?? 0) unread. Click to open Mail" : mail.hint)
    }
}

struct LatestMailTile: View {
    let compact: Bool
    @ObservedObject var mail = MailStore.shared

    var body: some View {
        TileBox {
            Scaled { u in
                if compact {
                    VStack(spacing: 2 * u) {
                        AppIcon.view(AppIcon.mail, 52 * u)
                        Text(mail.feed == .ready ? ((mail.info?.unread ?? 0) > 1 ? "+\((mail.info?.unread ?? 1) - 1)" : "Mail") : "·").font(RefStyle.title(15, u)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(spacing: 14 * u) {
                        AppIcon.view(AppIcon.mail, 62 * u)
                        if mail.feed == .ready, let i = mail.info, i.unread > 0 {
                            VStack(alignment: .leading, spacing: 2 * u) {
                                Text("\(i.sender) sent").font(RefStyle.caption(14, u)).foregroundStyle(.secondary).lineLimit(1)
                                Text(i.subject).font(.system(size: RefStyle.size(21, u), weight: .bold)).lineLimit(1)
                                if i.unread > 1 { Text("+\(i.unread - 1) more unread").font(RefStyle.caption(14, u)).foregroundStyle(.secondary).lineLimit(1) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Text(mail.feed == .ready ? "No unread mail" : mail.hint).font(RefStyle.title(18, u)).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        RoundButton(symbol: "square.and.pencil", diameter: 58 * u, glyph: 24 * u) { mail.compose() }.help("New message")
                    }
                    .padding(.horizontal, 22 * u)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { mail.tap() }
        .onAppear { mail.start() }
        .help(mail.feed == .ready ? "Latest unread mail. Click to open Mail" : mail.hint)
    }
}

// ═══ Notes ═════════════════════════════════════════════════════════════════

struct NoteInfo: Equatable {
    var title: String
    var body: String

    /// "title TAB plain text": the body without its first line when that repeats the title.
    static func parse(_ text: String) -> NoteInfo? {
        guard let tab = text.firstIndex(of: "\t") else { return nil }
        let title = String(text[..<tab])
        var lines = text[text.index(after: tab)...].components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if lines.first == title { lines.removeFirst() }
        return NoteInfo(title: title.isEmpty ? "Untitled" : title, body: lines.prefix(3).joined(separator: "\n"))
    }
}

final class NotesStore: ObservableObject {
    static let shared = NotesStore()
    static let usedKey = "info.notes.used"
    @Published var feed: AppFeed = .closed
    @Published var info: NoteInfo?
    private var timer: Timer?
    private var busy = false

    private var used: Bool { UserDefaults.standard.bool(forKey: NotesStore.usedKey) }

    private static let script = """
    tell application "Notes"
      set ds to modification date of every note
      if (count of ds) is 0 then return ""
      set bi to 1
      set bd to item 1 of ds
      repeat with i from 2 to count of ds
        if item i of ds is greater than bd then
          set bd to item i of ds
          set bi to i
        end if
      end repeat
      set n to note bi
      set b to plaintext of n
      if length of b > 240 then set b to text 1 thru 240 of b
      return (name of n) & tab & b
    end tell
    """

    func start() {
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in self?.refresh(userInitiated: false) }
            timer?.tolerance = 10
        }
        refresh(userInitiated: false)
    }

    func refresh(userInitiated: Bool) {
        guard Osa.isRunning(AppIcon.notes) else { feed = .closed; return }
        guard used || userInitiated else { feed = .needsClick; return }
        guard !busy else { return }
        busy = true
        if info == nil { feed = .loading }
        Osa.run(NotesStore.script) { [weak self] out in
            guard let self else { return }
            self.busy = false
            if let out {
                UserDefaults.standard.set(true, forKey: NotesStore.usedKey)
                self.info = NoteInfo.parse(out)
                self.feed = .ready
            } else {
                self.feed = self.info == nil ? .denied : .ready
            }
        }
    }

    func tap() {
        switch feed {
        case .closed:
            UserDefaults.standard.set(true, forKey: NotesStore.usedKey)
            Osa.launch(AppIcon.notes)
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.refresh(userInitiated: true) }
        case .needsClick: refresh(userInitiated: true)
        case .denied: Osa.openAutomationSettings()
        default: openNotes()
        }
    }

    func openNotes() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: AppIcon.notes) { NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) }
    }

    /// Makes a new, empty note in Notes and brings it forward.
    func compose() {
        UserDefaults.standard.set(true, forKey: NotesStore.usedKey)
        Osa.run("tell application \"Notes\"\nactivate\nmake new note with properties {body:\"\"}\nend tell") { [weak self] _ in self?.refresh(userInitiated: true) }
    }

    var hint: String {
        switch feed {
        case .closed: return "Open Notes"
        case .needsClick: return "Allow Notes"
        case .loading: return "Reading…"
        case .denied: return "Notes not allowed"
        case .ready: return "No notes yet"
        }
    }
}

/// The look of a note tile: Notes' icon, a bold title, two grey lines, a round compose button.
struct NoteFace: View {
    let compact: Bool
    let title: String?
    let body1: String
    let hint: String
    let compose: () -> Void
    var body: some View {
        Scaled { u in
            if compact {
                VStack(spacing: 2 * u) {
                    AppIcon.view(AppIcon.notes, 56 * u)
                    Text(title ?? "Note").font(RefStyle.title(13, u)).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, 4 * u).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 14 * u) {
                    AppIcon.view(AppIcon.notes, 62 * u)
                    VStack(alignment: .leading, spacing: 2 * u) {
                        if let title {
                            Text(title).font(RefStyle.title(19, u)).lineLimit(1)
                            if !body1.isEmpty { Text(body1).font(RefStyle.caption(14.5, u)).foregroundStyle(.secondary).lineLimit(2) }
                        } else {
                            Text(hint).font(RefStyle.title(18, u)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    RoundButton(symbol: "square.and.pencil", diameter: 58 * u, glyph: 24 * u, action: compose).help("New note")
                }
                .padding(.horizontal, 22 * u)
            }
        }
    }
}

struct LatestNoteTile: View {
    let compact: Bool
    @ObservedObject var notes = NotesStore.shared
    var body: some View {
        TileBox {
            NoteFace(compact: compact, title: notes.feed == .ready ? notes.info?.title : nil, body1: notes.info?.body ?? "", hint: notes.hint) { notes.compose() }
        }
        .contentShape(Rectangle())
        .onTapGesture { notes.tap() }
        .onAppear { notes.start() }
        .help(notes.feed == .ready ? "Your latest note. Click to open Notes" : notes.hint)
    }
}

// ═══ Apps: the folder tile and the launcher button ═════════════════════════

/// The favourites shown as four small icons (a folder), or a plain 2x2 squares button. Either opens the same
/// popover as the Apps widget.
struct AppsFolderTile: View {
    let glyph: Bool
    @Environment(\.dockEdge) var dockEdge
    @EnvironmentObject var store: Store
    @ObservedObject var usage = Usage.shared
    @ViewState private var open = false

    var body: some View {
        let favourites = store.config.favourites.filter { FileManager.default.fileExists(atPath: $0) }
        let shown = Array((favourites + Usage.mostUsed(usage.counts, excluding: favourites, limit: 4)).prefix(4))
        TileBox(active: open) {
            if glyph || shown.isEmpty {
                Scaled { u in
                    Image(systemName: "square.grid.2x2").font(.system(size: 36 * u, weight: .regular)).foregroundStyle(.primary.opacity(0.85))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                GeometryReader { g in
                    let side = (min(g.size.width, g.size.height) - 18) / 2
                    VStack(spacing: 4) {
                        ForEach(0..<2, id: \.self) { row in
                            HStack(spacing: 4) {
                                ForEach(0..<2, id: \.self) { col in
                                    let i = row * 2 + col
                                    if i < shown.count {
                                        Image(nsImage: NSWorkspace.shared.icon(forFile: shown[i])).resizable().frame(width: side, height: side)
                                    } else {
                                        Color.clear.frame(width: side, height: side)
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .popTap($open)
        .help("Apps: your favourites and the ones you use most")
        .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) {
            VStack(alignment: .leading, spacing: 14) {
                AppGrid(title: "Favourites", paths: favourites, empty: "Right-click any app here or in the launcher to add it.") { open = false }
                AppGrid(title: "Most used", paths: Usage.mostUsed(usage.counts, excluding: favourites, limit: 10), empty: "Apps you use often will show up here.") { open = false }
                HStack(spacing: 8) {
                    Button {
                        open = false
                        Launcher.shared.open()
                    } label: { Label("All Apps", systemImage: "square.grid.3x3").frame(maxWidth: .infinity) }
                        .help("Every app, full screen (Option-Space from anywhere)")
                    Button {
                        open = false
                        SettingsWindow.shared.show(dock: nil)
                    } label: { Label("Dock Settings", systemImage: "gearshape").frame(maxWidth: .infinity) }
                        .help("Add, remove and reorder what is on the dock, and change its look")
                }
                .controlSize(.large)
            }
            .padding(14).environmentObject(store)
        }
    }
}

// ═══ People ════════════════════════════════════════════════════════════════

struct PersonInfo: Identifiable {
    let id: String
    let name: String
    let phone: String?
    let email: String?
    let image: NSImage?
}

enum PersonAction: CaseIterable {
    case call, video, voice, message

    var symbol: String {
        switch self {
        case .call: return "phone.fill"
        case .video: return "video.fill"
        case .voice: return "mic.fill"
        case .message: return "message.fill"
        }
    }
    var colour: Color {
        switch self {
        case .call: return Color(red: 0.20, green: 0.78, blue: 0.35)
        case .video, .voice: return Color(red: 0.04, green: 0.52, blue: 1.0)
        case .message: return Color(red: 0.69, green: 0.32, blue: 0.87)
        }
    }
    var label: String {
        switch self {
        case .call: return "Call"
        case .video: return "FaceTime video"
        case .voice: return "FaceTime audio"
        case .message: return "Message"
        }
    }

    /// tel:, facetime:, facetime-audio: or sms: for this person; FaceTime also works with an email address.
    func url(for p: PersonInfo) -> URL? {
        let digits = p.phone.map { String($0.filter { $0.isNumber || $0 == "+" }) } ?? ""
        let number = digits.isEmpty ? nil : digits
        switch self {
        case .call: return number.flatMap { URL(string: "tel:\($0)") }
        case .video: return (number ?? p.email).flatMap { URL(string: "facetime:\($0)") }
        case .voice: return (number ?? p.email).flatMap { URL(string: "facetime-audio:\($0)") }
        case .message: return number.flatMap { URL(string: "sms:\($0)") }
        }
    }
}

final class PeopleStore: ObservableObject {
    static let shared = PeopleStore()
    @Published var status = CNContactStore.authorizationStatus(for: .contacts)
    @Published var cache: [String: PersonInfo] = [:]
    private let store = CNContactStore()
    private static let keys: [CNKeyDescriptor] = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactThumbnailImageDataKey as CNKeyDescriptor, CNContactPhoneNumbersKey as CNKeyDescriptor, CNContactEmailAddressesKey as CNKeyDescriptor]

    var granted: Bool { status == .authorized }

    /// Asks for access (macOS shows its prompt once); `done` runs on the main queue.
    func request(_ done: @escaping () -> Void = {}) {
        store.requestAccess(for: .contacts) { [weak self] _, _ in
            DispatchQueue.main.async { self?.status = CNContactStore.authorizationStatus(for: .contacts); done() }
        }
    }

    static func openSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts") { NSWorkspace.shared.open(u) }
    }

    private static func info(_ c: CNContact) -> PersonInfo {
        PersonInfo(id: c.identifier, name: CNContactFormatter.string(from: c, style: .fullName) ?? "Contact",
                   phone: c.phoneNumbers.first?.value.stringValue, email: c.emailAddresses.first.map { $0.value as String },
                   image: c.thumbnailImageData.flatMap { NSImage(data: $0) })
    }

    /// Reads the chosen contacts in the background (only when access is already given).
    func load(_ ids: [String]) {
        status = CNContactStore.authorizationStatus(for: .contacts)
        guard granted else { return }
        let want = ids.filter { !$0.isEmpty && cache[$0] == nil }
        guard !want.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async { [store] in
            var found: [PersonInfo] = []
            for id in want { if let c = try? store.unifiedContact(withIdentifier: id, keysToFetch: PeopleStore.keys) { found.append(PeopleStore.info(c)) } }
            DispatchQueue.main.async { for p in found { self.cache[p.id] = p } }
        }
    }

    /// Everyone, by name, for the picker.
    func everyone(_ done: @escaping ([PersonInfo]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [store] in
            var list: [PersonInfo] = []
            let req = CNContactFetchRequest(keysToFetch: PeopleStore.keys)
            req.sortOrder = .givenName
            try? store.enumerateContacts(with: req) { c, _ in list.append(PeopleStore.info(c)) }
            DispatchQueue.main.async { done(list) }
        }
    }
}

/// A round picture: the contact's photo, or a plain person.
struct Avatar: View {
    let person: PersonInfo?
    let diameter: CGFloat
    var body: some View {
        Group {
            if let img = person?.image {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color(white: 0.55)
                    Image(systemName: "person.fill").font(.system(size: diameter * 0.55)).foregroundStyle(.white.opacity(0.9)).offset(y: diameter * 0.08)
                }
            }
        }
        .frame(width: diameter, height: diameter).clipShape(Circle())
    }
}

/// A searchable list of contacts; choosing one calls `pick`.
struct ContactPicker: View {
    let pick: (PersonInfo) -> Void
    @ViewState private var all: [PersonInfo] = []
    @ViewState private var query = ""
    @ViewState private var loaded = false

    var body: some View {
        let shown = query.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(query) }
        VStack(alignment: .leading, spacing: 8) {
            Text("Choose a contact").font(.headline)
            TextField("Search", text: $query).textFieldStyle(.roundedBorder)
            if loaded && shown.isEmpty { Text("No contacts found.").font(.caption).foregroundStyle(.secondary) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(shown.prefix(80)) { p in
                        HStack(spacing: 8) {
                            Avatar(person: p, diameter: 26)
                            Text(p.name).font(.system(size: 12.5)).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle()).onTapGesture { pick(p) }
                    }
                }
            }
            .frame(height: 240)
        }
        .padding(12).frame(width: 260)
        .onAppear { PeopleStore.shared.everyone { all = $0; loaded = true } }
    }
}

/// Four round buttons for one person.
struct ActionRow: View {
    let person: PersonInfo?
    let diameter: CGFloat
    var body: some View {
        HStack(spacing: diameter * 0.5) {
            ForEach(PersonAction.allCases, id: \.self) { a in
                RoundButton(symbol: a.symbol, diameter: diameter, glyph: diameter * 0.42, fill: a.colour, foreground: .white, enabled: person.flatMap { a.url(for: $0) } != nil) {
                    if let p = person, let u = a.url(for: p) { NSWorkspace.shared.open(u) }
                }
                .help(a.label)
            }
        }
    }
}

enum PeopleDefaults {
    static func get(_ key: String) -> [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func set(_ key: String, _ v: [String]) { UserDefaults.standard.set(v, forKey: key) }
}

/// A person's picture, then green phone, blue video, blue voice and purple message buttons. Click the picture to
/// choose who.
struct ContactTile: View {
    let compact: Bool
    @Environment(\.dockEdge) var dockEdge
    @ObservedObject var people = PeopleStore.shared
    @ViewState private var open = false
    @ViewState private var chosen = PeopleDefaults.get("info.contact").first ?? ""
    @ViewState private var showActions = false

    private var person: PersonInfo? { people.cache[chosen] }

    var body: some View {
        TileBox(active: open) {
            Scaled { u in
                if compact {
                    avatar(46 * u).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(spacing: 0) {
                        avatar(40 * u)
                        Spacer(minLength: 6 * u)
                        ActionRow(person: person, diameter: 38 * u)
                    }
                    .padding(.horizontal, 12 * u)
                }
            }
        }
        .onAppear { people.load([chosen]) }
        .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) {
            if compact && person != nil && !showActions {
                VStack(spacing: 10) {
                    Text(person?.name ?? "").font(.headline)
                    ActionRow(person: person, diameter: 34)
                    Button("Change…") { showActions = true }.buttonStyle(.link)
                }
                .padding(14)
            } else {
                ContactPicker { p in
                    people.cache[p.id] = p
                    chosen = p.id
                    PeopleDefaults.set("info.contact", [p.id])
                    showActions = false
                    open = false
                }
            }
        }
    }

    @ViewBuilder private func avatar(_ d: CGFloat) -> some View {
        Avatar(person: person, diameter: d)
            .contentShape(Circle())
            .onTapGesture {
                if open { open = false; return }
                switch people.status {
                case .notDetermined: people.request { if people.granted { showActions = false; open = true } }
                case .authorized: showActions = false; open = true
                default: PeopleStore.openSettings()
                }
            }
            .help(person?.name ?? (people.status == .authorized ? "Click to choose a contact" : "Click to allow Contacts"))
    }
}

/// Three favourite contacts as round pictures. Click a face for call, video, voice and message.
struct FacesTile: View {
    let compact: Bool
    @Environment(\.dockEdge) var dockEdge
    @ObservedObject var people = PeopleStore.shared
    @ViewState private var open = false
    @ViewState private var slot = 0
    @ViewState private var choosing = false
    @ViewState private var ids = FacesTile.loadIDs()

    private static func loadIDs() -> [String] {
        let v = PeopleDefaults.get("info.faces")
        return (v + ["", "", ""]).prefix(3).map { $0 }
    }

    var body: some View {
        TileBox(active: open) {
            Scaled { u in
                if compact {
                    VStack(spacing: 3 * u) {
                        HStack(spacing: 3 * u) { face(0, 22 * u); face(1, 22 * u) }
                        HStack(spacing: 3 * u) { face(2, 22 * u); Color.clear.frame(width: 22 * u, height: 22 * u) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(spacing: 5 * u) { face(0, 82 * u); face(1, 82 * u); face(2, 82 * u) }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onAppear { people.load(ids) }
        .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) {
            let p = people.cache[ids[slot]]
            if choosing || p == nil {
                ContactPicker { picked in
                    people.cache[picked.id] = picked
                    ids[slot] = picked.id
                    PeopleDefaults.set("info.faces", ids)
                    choosing = false
                    open = false
                }
            } else {
                VStack(spacing: 10) {
                    Text(p?.name ?? "").font(.headline)
                    ActionRow(person: p, diameter: 34)
                    Button("Change…") { choosing = true }.buttonStyle(.link)
                }
                .padding(14)
            }
        }
    }

    private func face(_ i: Int, _ d: CGFloat) -> some View {
        Avatar(person: people.cache[ids[i]], diameter: d)
            .contentShape(Circle())
            .onTapGesture {
                if open { open = false; return }
                switch people.status {
                case .notDetermined: people.request { if people.granted { slot = i; choosing = true; open = true } }
                case .authorized: slot = i; choosing = false; open = true
                default: PeopleStore.openSettings()
                }
            }
            .help(people.cache[ids[i]]?.name ?? "Click to choose a contact")
    }
}
