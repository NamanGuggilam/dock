import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// What is in front of you, for "ask about this" (Shift-Command-Space): the text you have selected, or else the
/// document the front window shows, or else the words in that window. It is read only when you press the shortcut,
/// and sent to Claude only when you then ask something. Needs the Accessibility permission Ledge already has.
struct ScreenContext: Equatable {
    /// The app it came from ("Preview").
    var app: String
    /// What it is, in words that finish "about …" ("the selected text", "the document kerr.pdf").
    var what: String
    var text: String

    var label: String { "About \(what) in \(app)" + (text.isEmpty ? "" : " · \(text.count.formatted()) characters") }
}

enum ScreenReader {
    static let limit = 12000

    /// Cut to what one question can carry, on a line or word end when there is one near.
    static func trim(_ text: String, limit: Int = limit) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > limit else { return t }
        let cut = String(t.prefix(limit))
        if let i = cut.lastIndex(where: { $0 == "\n" || $0 == " " }), cut.distance(from: i, to: cut.endIndex) < 200 { return String(cut[..<i]) + " …" }
        return cut + " …"
    }

    /// A text or PDF file's words (nil for anything else, or a file too big to be a document someone reads).
    static func read(file url: URL) -> String? {
        guard url.isFileURL, let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return nil }
        if type.conforms(to: .pdf) {
            guard let doc = PDFDocument(url: url) else { return nil }
            var out = ""
            for i in 0..<min(doc.pageCount, 40) {
                out += (doc.page(at: i)?.string ?? "") + "\n"
                if out.count > limit { break }
            }
            return out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : out
        }
        guard type.conforms(to: .text) || type.conforms(to: .sourceCode) || ["md", "tex", "json", "csv", "log"].contains(url.pathExtension.lowercased()) else { return nil }
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size < 2_000_000 else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> (ok: Bool, value: String?) {
        var ref: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attribute as CFString, &ref)
        return (err == .success, ref as? String)
    }

    private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success, let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return (ref as! AXUIElement)
    }

    /// The words a window shows, top to bottom as the app lists them (bounded: big pages are cut short).
    private static func words(in window: AXUIElement) -> String {
        var out: [String] = []
        var count = 0
        var queue = [window]
        var seen = 0
        let stop = Date().addingTimeInterval(1.2)
        while !queue.isEmpty, seen < 4000, count < limit, Date() < stop {
            let e = queue.removeFirst()
            seen += 1
            let role = string(e, kAXRoleAttribute).value ?? ""
            if role == "AXSecureTextField" { continue }
            if ["AXStaticText", "AXTextArea", "AXTextField", "AXHeading"].contains(role), let v = string(e, kAXValueAttribute).value ?? string(e, kAXTitleAttribute).value {
                let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty, out.last != t {
                    out.append(t)
                    count += t.count
                }
            }
            var kids: CFTypeRef?
            if AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &kids) == .success, let kids = kids as? [AXUIElement] { queue.append(contentsOf: kids.prefix(400)) }
        }
        return out.joined(separator: "\n")
    }

    /// Press Command-C in the front app and take what lands on the clipboard, then put the clipboard back as it
    /// was. For apps (browsers, mostly) that do not tell the Mac what is selected.
    private static func copySelection() -> String? {
        let pb = NSPasteboard.general
        let before = pb.changeCount
        let saved: [[(NSPasteboard.PasteboardType, Data)]] = (pb.pasteboardItems ?? []).map { item in item.types.compactMap { t in item.data(forType: t).map { (t, $0) } } }
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: 8, keyDown: down)  // C
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
        var text: String?
        for _ in 0..<12 {
            Thread.sleep(forTimeInterval: 0.03)
            if pb.changeCount != before {
                text = pb.string(forType: .string)
                break
            }
        }
        guard pb.changeCount != before else { return nil }
        pb.clearContents()
        let items = saved.map { pairs -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (t, d) in pairs { item.setData(d, forType: t) }
            return item
        }
        if !items.isEmpty { pb.writeObjects(items) }
        return text
    }

    /// Read what is in front. Call before the bar takes the keyboard. `done` runs on the main thread; nil when
    /// there is nothing to read (or Ledge may not look: no Accessibility permission).
    static func capture(done: @escaping (ScreenContext?) -> Void) {
        guard AXIsProcessTrusted(), let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return done(nil) }
        let name = front.localizedName ?? "the app in front"
        DispatchQueue.global(qos: .userInitiated).async {
            let app = AXUIElementCreateApplication(front.processIdentifier)
            AXUIElementSetMessagingTimeout(app, 0.6)
            func finish(_ c: ScreenContext?) { DispatchQueue.main.async { done(c) } }

            // 1. What you have selected.
            var askedSelection = false
            if let focused = element(app, kAXFocusedUIElementAttribute) {
                let sel = string(focused, kAXSelectedTextAttribute)
                askedSelection = sel.ok
                if let s = sel.value, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return finish(ScreenContext(app: name, what: "the selected text", text: trim(s))) }
            }
            if !askedSelection, let s = copySelection(), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return finish(ScreenContext(app: name, what: "the selected text", text: trim(s)))
            }
            // 2. The document the front window shows.
            let window = element(app, kAXFocusedWindowAttribute)
            let title = window.flatMap { string($0, kAXTitleAttribute).value } ?? ""
            if let window, let doc = string(window, kAXDocumentAttribute).value, let url = URL(string: doc), let text = read(file: url) {
                return finish(ScreenContext(app: name, what: "the document \(url.lastPathComponent)", text: trim(text)))
            }
            // 3. The words in the window (browsers only list them once asked to).
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            let text = window.map { words(in: $0) } ?? ""
            if text.count > 40 || !title.isEmpty {
                return finish(ScreenContext(app: name, what: title.isEmpty ? "the front window" : "the window \u{201C}\(title.prefix(80))\u{201D}", text: trim(text)))
            }
            finish(nil)
        }
    }
}

/// The morning brief: today's weather and what Claude finished overnight (known on this Mac), then today's calendar
/// and the mail that needs you (from your Google account).
enum Brief {
    static func matches(_ query: String) -> Bool {
        let q = query.lowercased().trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        return ["brief", "morning brief", "my brief", "daily brief", "brief me", "good morning", "my day"].contains(q)
    }

    static let task = """
    Put together my brief for today, in this order and with these plain headings:
    TODAY: every event on my calendar today (from the list you were given), in time order (time and title); "Nothing scheduled." if none. Then one line for anything tomorrow morning before noon.
    NEEDS YOU: emails from the last 24 hours that a person wrote to me and that need a reply or an action (teachers, school, college, research, people I know). Leave out newsletters, promotions, receipts and automatic notifications. At most 6, each as: sender, subject, and in a few words what is needed. "Nothing needs a reply." if none.
    COMING UP: deadlines or due dates that fall within the next 3 days only (nothing later), from the calendar or from emails a person or my school sent me, not from marketing; at most 4; leave this heading out if there are none.
    Do not comment on which account this is or add anything after the last heading.
    """

    /// The lines Ledge knows by itself: the weather, and research answers saved since yesterday evening.
    static func local(weather: (now: Double, high: Double?, low: Double?, unit: String, place: String)?, research: [String]) -> [String] {
        var out: [String] = []
        if let w = weather {
            var line = "Weather\(w.place.isEmpty ? "" : " in \(w.place)"): \(Int(w.now.rounded()))\(w.unit) now"
            if let h = w.high, let l = w.low { line += ", high \(Int(h.rounded()))\(w.unit), low \(Int(l.rounded()))\(w.unit)" }
            out.append(line + ".")
        }
        if !research.isEmpty { out.append("Research finished: " + research.prefix(4).joined(separator: "; ") + (research.count > 4 ? "; and \(research.count - 4) more" : "") + ".") }
        return out
    }

    /// Research answers saved in the last `hours`, newest first, by their question words.
    static func recentResearch(hours: Double = 18, now: Date = Date()) -> [String] {
        let items = (try? FileManager.default.contentsOfDirectory(at: Research.outputFolder, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        let recent = items.compactMap { url -> (Date, String)? in
            guard url.pathExtension == "md", let d = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, now.timeIntervalSince(d) < hours * 3600 else { return nil }
            // "2026-12-11 1930 the-words" reads "the words".
            let words = url.deletingPathExtension().lastPathComponent.split(separator: " ").dropFirst(2).joined(separator: " ").replacingOccurrences(of: "-", with: " ")
            return (d, words.isEmpty ? url.lastPathComponent : words)
        }
        return recent.sorted { $0.0 > $1.0 }.map { $0.1 }
    }

    static func localNow() -> [String] {
        let w = Weather.shared
        return local(weather: w.temperature.map { ($0, w.high, w.low, w.unit, w.place) }, research: recentResearch())
    }
}

/// The Morning Brief tile: one click opens the Claude bar with today's brief.
struct BriefTile: View {
    var body: some View {
        TileBox {
            Image(systemName: "sun.max").font(.system(size: 18)).foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.34))
        }
        .onTapGesture {
            Bar.shared.open()
            BarModel.shared.ask("morning brief")
        }
        .help("Morning brief: today's calendar, the mail that needs you, the weather")
    }
}
