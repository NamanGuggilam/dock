import AppKit
import SwiftUI

/// Utility and creator widgets: web search, file search, emoji, screenshots, colour picker, converter,
/// recent downloads and text tools.
enum UtilityWidgets {
    static let defs: [WidgetDef] = [
        WidgetDef("webSearch", "Search the web", "Utilities", "magnifyingglass", span: 4) { compact in WebSearchTile(compact: compact) },
        WidgetDef("fileSearch", "Find files", "Apps & Files", "folder.badge.magnifyingglass", span: 4) { compact in FileSearchTile(compact: compact) },
        WidgetDef("emoji", "Emoji", "Utilities", "face.smiling", span: 3) { compact in EmojiTile(compact: compact) },
        WidgetDef("screenshot", "Screenshots", "Utilities", "camera.viewfinder", span: 2.6) { compact in ScreenshotTile(compact: compact) },
        WidgetDef("colorPicker", "Colour picker", "Utilities", "eyedropper", span: 1.6) { compact in ColorPickerTile(compact: compact) },
        WidgetDef("converter", "Converter", "Utilities", "arrow.left.arrow.right", span: 3) { compact in ConverterTile(compact: compact) },
        WidgetDef("recentDownloads", "Recent downloads", "Apps & Files", "arrow.down.circle") { _ in RecentDownloadsTile() },
        WidgetDef("textTools", "Text tools", "Utilities", "textformat") { _ in TextToolsTile() },
    ]

    /// Checks of this group's pure logic, run by `Ledge --self-test`: (what is checked, whether it holds).
    static func selfChecks() -> [(String, Bool)] {
        var r: [(String, Bool)] = []
        func add(_ what: String, _ ok: Bool) { r.append((what, ok)) }

        // Web search address
        add("search: plain words go to DuckDuckGo", UtilityLogic.searchURL("black hole")?.absoluteString == "https://duckduckgo.com/?q=black%20hole")
        add("search: & and + are encoded", UtilityLogic.searchURL("c++ & swift")?.absoluteString == "https://duckduckgo.com/?q=c%2B%2B%20%26%20swift")
        add("search: an address is opened as is", UtilityLogic.searchURL("github.com/NamanGuggilam")?.absoluteString == "https://github.com/NamanGuggilam")
        add("search: a full address keeps its scheme", UtilityLogic.searchURL("http://example.com/a?b=1")?.absoluteString == "http://example.com/a?b=1")
        add("search: a number is not an address", UtilityLogic.searchURL("3.14")?.host == "duckduckgo.com")
        add("search: words with a dot are a search", UtilityLogic.searchURL("what is github.com for")?.host == "duckduckgo.com")
        add("search: empty gives nothing", UtilityLogic.searchURL("   ") == nil)

        // File search results
        let home = "/Users/x"
        let out = "/Users/x/Documents/a.txt\n/Users/x/Library/Caches/b\n/Users/x/.hidden/c\n/System/d\n/Users/x/Documents/a.txt\n/Users/xylo/e\n/Users/x/Desktop/f.pdf\n"
        add("files: keeps only visible files under home, once each", UtilityLogic.pickFiles(out, home: home, limit: 30) == ["/Users/x/Documents/a.txt", "/Users/x/Desktop/f.pdf"])
        add("files: respects the limit", UtilityLogic.pickFiles("/Users/x/1\n/Users/x/2\n/Users/x/3", home: home, limit: 2).count == 2)

        // Converter
        func conv(_ v: Double, _ a: String, _ b: String) -> Double? { UtilityLogic.convert(v, from: a, to: b) }
        add("convert: 1 km is 1000 m", conv(1, "km", "m").map { abs($0 - 1000) < 1e-9 } ?? false)
        add("convert: 1 in is 2.54 cm", conv(1, "in", "cm").map { abs($0 - 2.54) < 1e-9 } ?? false)
        add("convert: 1 mi is about 1.609 km", conv(1, "mi", "km").map { abs($0 - 1.609344) < 1e-6 } ?? false)
        add("convert: 1 lb is about 453.592 g", conv(1, "lb", "g").map { abs($0 - 453.59237) < 1e-2 } ?? false)
        add("convert: 100 C is 212 F", conv(100, "°C", "°F").map { abs($0 - 212) < 1e-9 } ?? false)
        add("convert: 0 C is 273.15 K", conv(0, "°C", "K").map { abs($0 - 273.15) < 1e-9 } ?? false)
        add("convert: length to weight is refused", conv(1, "m", "kg") == nil)
        add("convert: unknown unit is refused", conv(1, "m", "furlong") == nil)
        add("convert: number parsing accepts a comma", UtilityLogic.parseNumber(" 2,5 ") == 2.5 && UtilityLogic.parseNumber("abc") == nil)
        add("convert: formatting trims zeros", UtilityLogic.formatNumber(1000) == "1,000" || UtilityLogic.formatNumber(1000) == "1000")

        // Colours
        add("colour: hex of orange", UtilityLogic.hex(r: 1, g: 0.5, b: 0) == "#FF8000")
        add("colour: hex clamps", UtilityLogic.hex(r: 2, g: -1, b: 0) == "#FF0000")
        add("colour: recent list puts newest first, no repeats, keeps three", UtilityLogic.pushRecent("#000000", into: ["#111111", "#000000", "#222222", "#333333"], limit: 3) == ["#000000", "#111111", "#222222"])

        // Emoji
        add("emoji: first emoji is found in text", UtilityLogic.firstEmoji(in: " hi 😀 there") == "😀")
        add("emoji: a flag or family stays whole", UtilityLogic.firstEmoji(in: "🇯🇵x") == "🇯🇵" && UtilityLogic.firstEmoji(in: "👨‍👩‍👧") == "👨‍👩‍👧")
        add("emoji: plain text and digits are not emoji", UtilityLogic.firstEmoji(in: "abc 123") == nil)

        // Screenshots
        let when = Date(timeIntervalSince1970: 0)
        add("screenshot: area to clipboard", UtilityLogic.captureArgs(.area, toDesktop: false, desktop: "/D", date: when) == ["-i", "-c"])
        add("screenshot: window to clipboard", UtilityLogic.captureArgs(.window, toDesktop: false, desktop: "/D", date: when) == ["-i", "-w", "-c"])
        add("screenshot: screen to clipboard", UtilityLogic.captureArgs(.screen, toDesktop: false, desktop: "/D", date: when) == ["-c"])
        let toFile = UtilityLogic.captureArgs(.screen, toDesktop: true, desktop: "/D", date: when)
        add("screenshot: Option saves a png on the Desktop", toFile.count == 1 && toFile[0].hasPrefix("/D/Screenshot ") && toFile[0].hasSuffix(".png"))
        add("screenshot: area to file keeps -i", UtilityLogic.captureArgs(.area, toDesktop: true, desktop: "/D", date: when).first == "-i")

        // Downloads
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_700_000_000)  // 2023-11-14 22:13 UTC
        let entries: [(String, Date)] = [("/a", now), ("/b", now.addingTimeInterval(-3600)), ("/c", now.addingTimeInterval(-86400 * 2)), ("/d", now.addingTimeInterval(-60))]
        add("downloads: counts only today", UtilityLogic.todayCount(entries.map(\.1), now: now, calendar: cal) == 3)
        add("downloads: newest first, limited", UtilityLogic.newest(entries, limit: 2) == ["/a", "/d"])

        // Text tools
        add("text: upper", UtilityLogic.transform("Hello there", .upper) == "HELLO THERE")
        add("text: lower", UtilityLogic.transform("Hello THERE", .lower) == "hello there")
        add("text: title case", UtilityLogic.transform("the QUICK brown fox", .title) == "The Quick Brown Fox")
        add("text: tidy trims and collapses spaces, keeps lines", UtilityLogic.transform("  a   b \t c  \n  d    e ", .tidy) == "a b c\nd e")
        add("text: counts", UtilityLogic.counts("one two\nthree  four") == (words: 4, characters: 19))
        add("text: counts of nothing", UtilityLogic.counts("") == (words: 0, characters: 0))
        return r
    }
}

// MARK: - Pure logic

/// The testable parts of the utility widgets: nothing here opens, runs or reads anything.
enum UtilityLogic {
    // Web search -----------------------------------------------------------

    /// Top-level domains accepted as "this is an address, not a search" when there is no scheme. A short list on
    /// purpose: "notes.txt" or "3.14" should stay searches.
    private static let tlds: Set<String> = ["com", "org", "net", "io", "dev", "app", "ai", "co", "edu", "gov", "me", "us", "uk", "de", "fr", "xyz", "info", "tv", "gg", "ly", "sh", "to", "ca", "au", "in", "jp", "nl", "se", "ch", "es", "it", "ru", "br", "eu", "fm", "so", "ws", "cc", "page", "site", "online", "tech", "cloud"]

    /// Where Return should take you: the address itself if the text is one, otherwise a DuckDuckGo search.
    static func searchURL(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return nil }
        if let address = addressURL(t) { return address }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let q = t.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "https://duckduckgo.com/?q=" + q)
    }

    /// The text as a web address, or nil when it is words to search for.
    static func addressURL(_ t: String) -> URL? {
        if t.rangeOfCharacter(from: .whitespacesAndNewlines) != nil { return nil }
        let lower = t.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            guard let u = URL(string: t), let host = u.host, !host.isEmpty else { return nil }
            return u
        }
        // Host is everything up to the first / ? or #, without a :port.
        var host = String(t.prefix { !"/?#".contains($0) })
        if let colon = host.lastIndex(of: ":"), host[host.index(after: colon)...].allSatisfy(\.isNumber) { host = String(host[..<colon]) }
        let labels = host.lowercased().split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }),
              let tld = labels.last, tlds.contains(String(tld)) else { return nil }
        return URL(string: "https://" + t)
    }

    // File search ----------------------------------------------------------

    /// Picks what to show from mdfind's output: paths under the home folder, none hidden or inside Library or
    /// node_modules (that is mostly noise), each once, up to `limit`.
    static func pickFiles(_ output: String, home: String, limit: Int) -> [String] {
        var seen = Set<String>(), picked: [String] = []
        for line in output.split(separator: "\n") {
            let p = String(line)
            guard p.hasPrefix(home + "/"), !p.contains("/."), !p.contains("/Library/"), !p.contains("/node_modules/"), seen.insert(p).inserted else { continue }
            picked.append(p)
            if picked.count >= limit { break }
        }
        return picked
    }

    // Converter ------------------------------------------------------------

    struct Unit_ { let kind: String; let label: String; let unit: Dimension }
    /// Every unit the converter knows, grouped by kind. Foundation does the arithmetic.
    static let units: [Unit_] = [
        .init(kind: "Length", label: "mm", unit: UnitLength.millimeters), .init(kind: "Length", label: "cm", unit: UnitLength.centimeters),
        .init(kind: "Length", label: "m", unit: UnitLength.meters), .init(kind: "Length", label: "km", unit: UnitLength.kilometers),
        .init(kind: "Length", label: "in", unit: UnitLength.inches), .init(kind: "Length", label: "ft", unit: UnitLength.feet),
        .init(kind: "Length", label: "mi", unit: UnitLength.miles),
        .init(kind: "Weight", label: "g", unit: UnitMass.grams), .init(kind: "Weight", label: "kg", unit: UnitMass.kilograms),
        .init(kind: "Weight", label: "oz", unit: UnitMass.ounces), .init(kind: "Weight", label: "lb", unit: UnitMass.pounds),
        .init(kind: "Temperature", label: "°C", unit: UnitTemperature.celsius), .init(kind: "Temperature", label: "°F", unit: UnitTemperature.fahrenheit),
        .init(kind: "Temperature", label: "K", unit: UnitTemperature.kelvin),
    ]
    static let kinds = ["Length", "Weight", "Temperature"]

    /// `value` in unit `from` expressed in unit `to`; nil if a unit is unknown or they measure different things.
    static func convert(_ value: Double, from: String, to: String) -> Double? {
        guard let a = units.first(where: { $0.label == from }), let b = units.first(where: { $0.label == to }), a.kind == b.kind else { return nil }
        return Measurement(value: value, unit: a.unit).converted(to: b.unit).value
    }

    /// A number typed by a person: a comma is allowed as the decimal mark.
    static func parseNumber(_ text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !t.isEmpty, let v = Double(t), v.isFinite else { return nil }
        return v
    }

    /// Up to six significant digits, no trailing zeros.
    static func formatNumber(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.usesSignificantDigits = true
        f.maximumSignificantDigits = 6
        f.minimumSignificantDigits = 1
        return f.string(from: NSNumber(value: v)) ?? "\(v)"
    }

    // Colours --------------------------------------------------------------

    /// "#RRGGBB" from 0...1 components.
    static func hex(r: Double, g: Double, b: Double) -> String {
        func byte(_ v: Double) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }

    /// The recent-colours list after picking `hex`: newest first, no repeats, at most `limit`.
    static func pushRecent(_ hex: String, into list: [String], limit: Int) -> [String] {
        Array(([hex] + list.filter { $0 != hex }).prefix(limit))
    }

    static func color(hex: String) -> Color {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard s.count == 6, let n = Int(s, radix: 16) else { return .gray }
        return Color(.sRGB, red: Double((n >> 16) & 255) / 255, green: Double((n >> 8) & 255) / 255, blue: Double(n & 255) / 255)
    }

    // Emoji ----------------------------------------------------------------

    /// The first emoji (a whole character: flags and families included) in some text, or nil.
    static func firstEmoji(in text: String) -> String? {
        for ch in text {
            guard let first = ch.unicodeScalars.first, first.properties.isEmoji else { continue }
            // Digits, # and * are "emoji" only as keycap bases; skip them unless they are really a keycap.
            if first.value < 0x80 && ch.unicodeScalars.count < 2 { continue }
            return String(ch)
        }
        return nil
    }

    // Screenshots ----------------------------------------------------------

    enum Capture { case area, window, screen }

    /// Arguments for /usr/sbin/screencapture. Normally the picture goes to the clipboard (-c); with `toDesktop`
    /// it is a png file on the Desktop instead.
    static func captureArgs(_ mode: Capture, toDesktop: Bool, desktop: String, date: Date) -> [String] {
        var args: [String]
        switch mode {
        case .area: args = ["-i"]
        case .window: args = ["-i", "-w"]
        case .screen: args = []
        }
        if toDesktop {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
            args.append(desktop + "/Screenshot " + f.string(from: date) + ".png")
        } else {
            args.append("-c")
        }
        return args
    }

    // Downloads ------------------------------------------------------------

    static func todayCount(_ dates: [Date], now: Date, calendar: Calendar = .current) -> Int {
        dates.filter { calendar.isDate($0, inSameDayAs: now) }.count
    }

    /// Paths newest first.
    static func newest(_ entries: [(String, Date)], limit: Int) -> [String] {
        Array(entries.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0))
    }

    // Text tools -----------------------------------------------------------

    enum TextChange { case upper, lower, title, tidy }

    static func transform(_ s: String, _ change: TextChange) -> String {
        switch change {
        case .upper: return s.uppercased()
        case .lower: return s.lowercased()
        case .title: return s.capitalized
        case .tidy:
            // Runs of spaces and tabs become one space; each line is trimmed; the line breaks stay.
            let collapsed = s.replacingOccurrences(of: "[ \\t\u{00A0}]+", with: " ", options: .regularExpression)
            return collapsed.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    static func counts(_ s: String) -> (words: Int, characters: Int) {
        (s.split(whereSeparator: { $0.isWhitespace }).count, s.count)
    }
}

// MARK: - Shared pieces

/// A rounded text field with a leading symbol and an optional trailing button, for the search tiles.
private struct UtilField: View {
    let placeholder: String
    let symbol: String
    @Binding var text: String
    var busy = false
    var focus: FocusState<Bool>.Binding
    var submit: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain).font(.system(size: 13)).focused(focus).onSubmit(submit)
            if busy {
                ProgressView().controlSize(.small).scaleEffect(0.7)
            } else {
                Button(action: submit) { Image(systemName: "arrow.right.circle.fill").font(.system(size: 17)).foregroundStyle(text.isEmpty ? Color.secondary : Color.accentColor) }
                    .buttonStyle(.plain).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty).help("Go")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

/// Copies text to the clipboard.
private func copyToClipboard(_ s: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(s, forType: .string)
}

/// Runs a command off the main thread and calls `done` on the main thread with its output.
/// Used for things that can take time (mdfind, screencapture) so the dock never waits on them.
private func runOffMain(_ path: String, _ args: [String], done: (() -> Void)? = nil) {
    DispatchQueue.global(qos: .userInitiated).async {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
        if let done { DispatchQueue.main.async(execute: done) }
    }
}

/// The square form of a wide widget: an icon in a tile that opens `content` in a popover.
private struct IconPopover<Content: View>: View {
    let symbol: String
    let help: String
    @ViewBuilder var content: (_ close: @escaping () -> Void) -> Content
    @Environment(\.dockEdge) var dockEdge
    @ViewState private var open = false

    var body: some View {
        TileBox(active: open) { Image(systemName: symbol).font(.system(size: 19)) }
            .popTap($open)
            .help(help)
            .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) { content { open = false } }
    }
}

// MARK: - 1. Search the web

struct WebSearchTile: View {
    let compact: Bool

    var body: some View {
        if compact {
            IconPopover(symbol: "magnifyingglass", help: "Search the web") { close in
                WebSearchField(onDone: close).frame(width: 300).padding(12)
            }
        } else {
            TileBox { WebSearchField(onDone: {}).padding(.horizontal, 8) }
        }
    }
}

private struct WebSearchField: View {
    var onDone: () -> Void
    @ViewState private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        UtilField(placeholder: "Search web…", symbol: "magnifyingglass", text: $text, focus: $focused, submit: go)
            .help("Type words to search the web, or an address like github.com to open it. Return opens your browser.")
            .onAppear { focused = true }
    }

    private func go() {
        guard let url = UtilityLogic.searchURL(text) else { return }
        NSWorkspace.shared.open(url)
        text = ""
        focused = false
        onDone()
    }
}

// MARK: - 2. Find files

/// Runs mdfind in the background; a new search stops the one before it.
final class FileFinder: ObservableObject {
    @Published var results: [String] = []
    @Published var running = false
    @Published var searched = false
    private var process: Process?
    private var generation = 0

    func search(_ text: String) {
        let query = text.trimmingCharacters(in: .whitespaces)
        generation += 1
        let mine = generation
        process?.terminate()
        process = nil
        guard !query.isEmpty else { running = false; results = []; searched = false; return }
        running = true
        let home = NSHomeDirectory()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        p.arguments = ["-onlyin", home, "-name", query]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        process = p
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do { try p.run() } catch {
                DispatchQueue.main.async { if let self, self.generation == mine { self.running = false; self.searched = true; self.results = [] } }
                return
            }
            // Read in pieces and stop once there is plenty to choose from: a broad name can match thousands of files.
            var data = Data()
            while true {
                let chunk = pipe.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                data.append(chunk)
                if data.filter({ $0 == 10 }).count >= 400 { p.terminate(); break }
            }
            p.waitUntilExit()
            let picked = UtilityLogic.pickFiles(String(decoding: data, as: UTF8.self), home: home, limit: 30)
            DispatchQueue.main.async {
                guard let self, self.generation == mine else { return }  // a newer search took over
                self.results = picked
                self.running = false
                self.searched = true
            }
        }
    }
}

struct FileSearchTile: View {
    let compact: Bool
    @Environment(\.dockEdge) var dockEdge
    @StateObject private var finder = FileFinder()
    @ViewState private var text = ""
    @ViewState private var open = false
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if compact {
                TileBox(active: open) { Image(systemName: "folder.badge.magnifyingglass").font(.system(size: 19)) }.popTap($open)
            } else {
                TileBox { field.padding(.horizontal, 8) }
            }
        }
        .help("Find files by name in your home folder")
        .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) { popover }
    }

    private var field: some View {
        UtilField(placeholder: "Find files…", symbol: "doc.text.magnifyingglass", text: $text, busy: finder.running, focus: $focused, submit: go)
    }

    private var popover: some View {
        VStack(alignment: .leading, spacing: 8) {
            if compact { field }
            if finder.results.isEmpty {
                Text(finder.running ? "Searching…" : finder.searched ? "Nothing found" : "Type a name and press Return").font(.system(size: 12)).foregroundStyle(.secondary).padding(4)
            } else {
                ScrollView { VStack(spacing: 0) { ForEach(finder.results, id: \.self) { FileRow(path: $0) } } }.frame(maxHeight: 360)
            }
        }
        .padding(12).frame(width: 320)
        .onAppear { if compact { focused = true } }
    }

    private func go() {
        if text.trimmingCharacters(in: .whitespaces).isEmpty { return }
        finder.search(text)
        open = true
    }
}

// MARK: - 3. Emoji

/// Favourite emoji, kept in UserDefaults.
final class EmojiFavourites: ObservableObject {
    static let shared = EmojiFavourites()
    static let key = "util.emoji"
    static let standard = ["😀", "😂", "🥹", "😍", "😎", "👍", "🙏", "🎉", "🔥", "❤️"]
    @Published var list: [String]

    init() {
        let saved = UserDefaults.standard.stringArray(forKey: EmojiFavourites.key) ?? []
        list = saved.count == 10 ? saved : EmojiFavourites.standard
    }

    func replace(_ i: Int, with emoji: String) {
        guard list.indices.contains(i) else { return }
        list[i] = emoji
        UserDefaults.standard.set(list, forKey: EmojiFavourites.key)
    }
}

struct EmojiTile: View {
    let compact: Bool
    @Environment(\.dockEdge) var dockEdge
    @ObservedObject var favourites = EmojiFavourites.shared
    @ViewState private var open = false
    @ViewState private var flash: Int?

    var body: some View {
        if compact {
            TileBox(active: open) { Text(favourites.list.first ?? "😀").font(.system(size: 24)) }
                .popTap($open)
                .help("Emoji: click one to copy it")
                .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) { grid(cell: 34).padding(12) }
        } else {
            TileBox { grid(cell: 24).padding(.horizontal, 6) }
        }
    }

    /// Two rows of five, and a plus that opens the system emoji picker.
    private func grid(cell: CGFloat) -> some View {
        HStack(spacing: 2) {
            VStack(spacing: 2) {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: 2) { ForEach(0..<5, id: \.self) { slot(row * 5 + $0, cell: cell) } }
                }
            }
            Button { NSApp.orderFrontCharacterPalette(nil) } label: {
                Image(systemName: "plus").font(.system(size: cell * 0.5, weight: .semibold)).foregroundStyle(.secondary).frame(width: cell * 0.8, height: cell * 2 + 2)
            }
            .buttonStyle(.plain).help("Open the emoji picker. Pick one there and it goes into the app you are typing in.")
        }
    }

    private func slot(_ i: Int, cell: CGFloat) -> some View {
        let emoji = favourites.list[i]
        let copied = flash == i
        return Button {
            copyToClipboard(emoji)
            flash = i
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { if flash == i { flash = nil } }
        } label: {
            ZStack {
                Text(emoji).font(.system(size: cell * 0.66)).opacity(copied ? 0.25 : 1)
                if copied { Image(systemName: "checkmark").font(.system(size: cell * 0.45, weight: .bold)).foregroundStyle(.green) }
            }
            .frame(width: cell, height: cell)
        }
        .buttonStyle(.plain)
        .help("Click to copy. Right-click to replace it with the emoji on your clipboard.")
        .contextMenu {
            Button("Replace with the emoji on the clipboard") {
                if let e = UtilityLogic.firstEmoji(in: NSPasteboard.general.string(forType: .string) ?? "") { favourites.replace(i, with: e) }
            }
        }
    }
}

// MARK: - 4. Screenshots

struct ScreenshotTile: View {
    let compact: Bool
    @Environment(\.dockEdge) var dockEdge
    @ViewState private var open = false

    var body: some View {
        if compact {
            TileBox(active: open) { Image(systemName: "camera.viewfinder").font(.system(size: 20)) }
                .popTap($open)
                .help("Screenshots")
                .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) { buttons.padding(12) }
        } else {
            TileBox { buttons }
        }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            round("rectangle.dashed", "Capture an area. Hold Option to save to the Desktop instead of the clipboard.", .area)
            round("macwindow", "Capture a window. Hold Option to save to the Desktop instead of the clipboard.", .window)
            round("display", "Capture the whole screen. Hold Option to save to the Desktop instead of the clipboard.", .screen)
        }
    }

    private func round(_ symbol: String, _ help: String, _ mode: UtilityLogic.Capture) -> some View {
        Button { capture(mode) } label: {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(width: 36, height: 36)
                .background(Color.primary.opacity(0.1), in: Circle())
        }
        .buttonStyle(.plain).help(help)
    }

    private func capture(_ mode: UtilityLogic.Capture) {
        let toDesktop = NSEvent.modifierFlags.contains(.option)
        let desktop = NSSearchPathForDirectoriesInDomains(.desktopDirectory, .userDomainMask, true).first ?? NSHomeDirectory() + "/Desktop"
        let args = UtilityLogic.captureArgs(mode, toDesktop: toDesktop, desktop: desktop, date: Date())
        open = false
        // A moment for the popover to leave, so it is not in the picture. macOS may ask for Screen Recording the first time.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { runOffMain("/usr/sbin/screencapture", args) }
    }
}

// MARK: - 5. Colour picker

struct ColorPickerTile: View {
    let compact: Bool
    @ViewState private var recent: [String] = ColorPickerTile.load()
    @ViewState private var copied: String?

    static let key = "util.colors"
    static func load() -> [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    /// The sampler has to stay alive while it is on screen.
    private static var sampler: NSColorSampler?

    var body: some View {
        TileBox {
            if compact {
                VStack(spacing: 4) {
                    eyedropper(size: 22)
                    if let last = recent.first { swatch(last, size: 20) } else { RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [3])).frame(width: 20, height: 20) }
                }
            } else {
                // 2x2: the three latest colours and the eyedropper.
                VStack(spacing: 4) {
                    HStack(spacing: 4) { cell(0); cell(1) }
                    HStack(spacing: 4) { cell(2); eyedropper(size: 22) }
                }
                .padding(6)
            }
        }
    }

    @ViewBuilder private func cell(_ i: Int) -> some View {
        if i < recent.count { swatch(recent[i], size: 22) } else { RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [3])).frame(width: 22, height: 22) }
    }

    private func swatch(_ hex: String, size: CGFloat) -> some View {
        Button {
            copyToClipboard(hex)
            copied = hex
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { if copied == hex { copied = nil } }
        } label: {
            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(UtilityLogic.color(hex: hex)).frame(width: size, height: size)
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
                .overlay { if copied == hex { Image(systemName: "checkmark").font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(.white).shadow(radius: 2) } }
        }
        .buttonStyle(.plain).help(copied == hex ? "Copied \(hex)" : "\(hex): click to copy again")
    }

    private func eyedropper(size: CGFloat) -> some View {
        Button(action: pick) {
            Image(systemName: "eyedropper").font(.system(size: size * 0.7, weight: .medium)).frame(width: size, height: size)
        }
        .buttonStyle(.plain).help("Pick a colour from anywhere on the screen. Its hex code is copied.")
    }

    private func pick() {
        let sampler = NSColorSampler()
        ColorPickerTile.sampler = sampler
        sampler.show { color in
            ColorPickerTile.sampler = nil
            guard let c = color?.usingColorSpace(.sRGB) else { return }
            let hex = UtilityLogic.hex(r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent))
            copyToClipboard(hex)
            recent = UtilityLogic.pushRecent(hex, into: recent, limit: 3)
            UserDefaults.standard.set(recent, forKey: ColorPickerTile.key)
        }
    }
}

// MARK: - 6. Converter

struct ConverterTile: View {
    let compact: Bool
    @Environment(\.dockEdge) var dockEdge
    @ViewState private var open = false

    var body: some View {
        if compact {
            TileBox(active: open) { Image(systemName: "arrow.left.arrow.right").font(.system(size: 19)) }
                .popTap($open)
                .help("Convert lengths, weights and temperatures")
                .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) { ConverterBody(big: true).frame(width: 260).padding(14) }
        } else {
            TileBox { ConverterBody(big: false).padding(.horizontal, 8) }
        }
    }
}

private struct ConverterBody: View {
    let big: Bool
    @ViewState private var text = "1"
    @ViewState private var from = "km"
    @ViewState private var to = "mi"

    private var fromKind: String { UtilityLogic.units.first { $0.label == from }?.kind ?? "Length" }
    private var result: String {
        guard let v = UtilityLogic.parseNumber(text), let out = UtilityLogic.convert(v, from: from, to: to) else { return "—" }
        return UtilityLogic.formatNumber(out)
    }

    var body: some View {
        VStack(spacing: big ? 10 : 1) {
            HStack(spacing: 4) {
                TextField("0", text: $text).textFieldStyle(.plain).font(.system(size: big ? 16 : 12.5, weight: .medium, design: .rounded)).multilineTextAlignment(.trailing)
                    .padding(.horizontal, 5).padding(.vertical, big ? 5 : 2)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .frame(width: big ? 90 : 52)
                    .help("The number to convert")
                fromMenu
                Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                toMenu
            }
            Text(result + " " + to).font(.system(size: big ? 26 : 15, weight: .semibold, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity, alignment: big ? .center : .trailing)
                .help("The converted value")
        }
    }

    /// Any unit, grouped by kind. Changing the kind moves the target to a unit of the same kind.
    private var fromMenu: some View {
        Menu {
            ForEach(UtilityLogic.kinds, id: \.self) { kind in
                Section(kind) {
                    ForEach(UtilityLogic.units.filter { $0.kind == kind }, id: \.label) { u in
                        Button(u.label) {
                            from = u.label
                            if UtilityLogic.units.first(where: { $0.label == to })?.kind != kind { to = UtilityLogic.units.first { $0.kind == kind && $0.label != u.label }?.label ?? u.label }
                        }
                    }
                }
            }
        } label: { Text(from).font(.system(size: big ? 13 : 11.5, weight: .medium)) }
            .menuStyle(.borderlessButton).fixedSize().help("Convert from")
    }

    /// Only units of the same kind as the source.
    private var toMenu: some View {
        Menu {
            ForEach(UtilityLogic.units.filter { $0.kind == fromKind }, id: \.label) { u in Button(u.label) { to = u.label } }
        } label: { Text(to).font(.system(size: big ? 13 : 11.5, weight: .medium)) }
            .menuStyle(.borderlessButton).fixedSize().help("Convert to")
    }
}

// MARK: - 7. Recent downloads

/// What is in ~/Downloads, read in the background.
final class DownloadsModel: ObservableObject {
    @Published var todayCount = 0
    @Published var newest: [String] = []

    func refresh() {
        DispatchQueue.global(qos: .utility).async {
            let dir = (NSHomeDirectory() as NSString).appendingPathComponent("Downloads")
            let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .creationDateKey, .contentModificationDateKey]
            let urls = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
            let entries: [(String, Date)] = urls.map { u in
                let v = try? u.resourceValues(forKeys: Set(keys))
                return (u.path, v?.addedToDirectoryDate ?? v?.creationDate ?? v?.contentModificationDate ?? .distantPast)
            }
            let count = UtilityLogic.todayCount(entries.map(\.1), now: Date())
            let top = UtilityLogic.newest(entries, limit: 15)
            DispatchQueue.main.async { self.todayCount = count; self.newest = top }
        }
    }
}

struct RecentDownloadsTile: View {
    @Environment(\.dockEdge) var dockEdge
    @StateObject private var model = DownloadsModel()
    @ViewState private var open = false
    private let tick = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    var body: some View {
        TileBox(active: open) {
            VStack(spacing: 1) {
                Image(systemName: "arrow.down.circle").font(.system(size: 19))
                Text("\(model.todayCount)").font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .popTap($open) { model.refresh() }
        .help(model.todayCount == 1 ? "1 download today" : "\(model.todayCount) downloads today")
        .onAppear { model.refresh() }
        .onReceive(tick) { _ in model.refresh() }
        .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Newest in Downloads").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                if model.newest.isEmpty {
                    Text("Nothing in Downloads").font(.system(size: 12)).foregroundStyle(.secondary).padding(4)
                } else {
                    ScrollView { VStack(spacing: 0) { ForEach(model.newest, id: \.self) { FileRow(path: $0) } } }.frame(maxHeight: 380)
                }
            }
            .padding(12).frame(width: 300)
        }
    }
}

// MARK: - 8. Text tools

struct TextToolsTile: View {
    @Environment(\.dockEdge) var dockEdge
    @ViewState private var open = false
    @ViewState private var message = "Works on the text on your clipboard"

    var body: some View {
        TileBox(active: open) { Image(systemName: "textformat").font(.system(size: 19)) }
            .popTap($open) { message = "Works on the text on your clipboard" }
            .help("Change the text on your clipboard: capitals, spacing, counts")
            .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        change("UPPER", .upper); change("lower", .lower); change("Title Case", .title)
                    }
                    Button { change(.tidy, name: "Tidied") } label: { Label("Trim and collapse spaces", systemImage: "arrow.down.right.and.arrow.up.left").frame(maxWidth: .infinity) }
                    Button(action: count) { Label("Count words and characters", systemImage: "number").frame(maxWidth: .infinity) }
                    Text(message).font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
                .controlSize(.regular).padding(14).frame(width: 270)
            }
    }

    private func change(_ title: String, _ c: UtilityLogic.TextChange) -> some View {
        Button(title) { change(c, name: title) }.frame(maxWidth: .infinity)
    }

    private func change(_ c: UtilityLogic.TextChange, name: String) {
        guard let s = NSPasteboard.general.string(forType: .string), !s.isEmpty else { message = "There is no text on the clipboard"; return }
        copyToClipboard(UtilityLogic.transform(s, c))
        message = "Done: the clipboard now holds the \(c == .tidy ? "tidied" : name) text"
    }

    private func count() {
        guard let s = NSPasteboard.general.string(forType: .string), !s.isEmpty else { message = "There is no text on the clipboard"; return }
        let n = UtilityLogic.counts(s)
        message = "\(n.words) word\(n.words == 1 ? "" : "s"), \(n.characters) character\(n.characters == 1 ? "" : "s")"
    }
}
