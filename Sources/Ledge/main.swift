import AppKit
import SwiftUI

// Ledge: a Dock that does more. It takes the Dock's place: a strip of live tiles (clock, weather, focus timer, system, clipboard, keep
// awake, a file shelf) and your own apps and folders. Runs as an accessory app (no Dock icon, no menu bar).
let args = CommandLine.arguments

// `Ledge --self-test`: checks the pure logic and exits (0 = all good). No window, no clipboard, no network.
if args.contains("--self-test") {
    var failed = 0
    func check(_ name: String, _ ok: Bool) {
        print("\(ok ? "ok  " : "FAIL") \(name)")
        if !ok { failed += 1 }
    }
    check("strip length: what the tiles need", StripController.length(content: 420, available: 2000) == 420)
    check("strip length: capped to the screen", StripController.length(content: 4000, available: 900) == 900 - 16)
    check("running apps: the ones not pinned come after, once each", RunningApps.extras(running: ["/a.app", "/b.app", "/c.app", "/b.app"], pinned: ["/a.app"]) == ["/b.app", "/c.app"])
    check("starting apps: Finder first, no repeats", { () -> Bool in
        let pins = Store.startingPins(keeping: [Pinned(path: "/System/Library/CoreServices/Finder.app"), Pinned(path: "/tmp")]).map(\.path)
        return pins.first == "/System/Library/CoreServices/Finder.app" && pins.last == "/tmp" && Set(pins).count == pins.count
    }())
    check("most used: by count, favourites and missing apps left out", Usage.mostUsed(["/a.app": 5, "/b.app": 9, "/c.app": 2, "/gone.app": 50], excluding: ["/a.app"], limit: 5, exists: { $0 != "/gone.app" }) == ["/b.app", "/c.app"])
    check("placement: centre, start and end along the bottom", { () -> Bool in
        let area = NSRect(x: 0, y: 0, width: 1000, height: 600)
        let f = { (a: Align) in StripController.place(edge: .bottom, align: a, long: 400, thick: 74, in: area) }
        return f(.center).minX == 300 && f(.start).minX == 8 && f(.end).maxX == 992 && f(.center).minY == 8
    }())
    check("placement: start is the top on a side edge", StripController.place(edge: .left, align: .start, long: 200, thick: 74, in: NSRect(x: 0, y: 0, width: 1000, height: 600)).maxY == 592)
    check("auto-hide: hidden shows at the edge under the strip only", { () -> Bool in
        let screen = NSRect(x: 0, y: 0, width: 1000, height: 600), strip = NSRect(x: 300, y: 8, width: 400, height: 74)
        let at = { (x: CGFloat, y: CGFloat, shown: Bool) in StripController.shouldShow(pointer: NSPoint(x: x, y: y), strip: strip, screen: screen, edge: .bottom, revealed: shown, busy: false) }
        return at(500, 1, false) && !at(500, 40, false) && !at(50, 1, false) && at(500, 40, true) && at(500, 2, true) && !at(500, 200, true)
    }())
    check("auto-hide: something of ours open keeps it up", StripController.shouldShow(pointer: NSPoint(x: 0, y: 500), strip: NSRect(x: 300, y: 8, width: 400, height: 74), screen: NSRect(x: 0, y: 0, width: 1000, height: 600), edge: .bottom, revealed: true, busy: true))
    check("settings: an older save takes defaults for new keys", { () -> Bool in
        let old = Data(#"{"edge":"left","pinned":[],"hidden":["weather"]}"#.utf8)
        guard let c = try? JSONDecoder().decode(Config.self, from: old) else { return false }
        return c.version == 1 && c.edge == .left && c.rest == .hide && c.tile == 58 && c.hidden == [.weather]
    }())
    check("colour: hex round trip", Color(hex: "#5B8DEF")?.hex == "#5B8DEF" && Color(hex: "nope") == nil)
    check("zen: whole words close an app, parts of words do not", Zen.blocks("Apple TV", list: ["TV"]) && Zen.blocks("Crunchyroll", list: ["crunchyroll"]) && Zen.blocks("Prime Video", list: ["Prime Video"]) && !Zen.blocks("Activity Monitor", list: ["TV", "Max"]) && !Zen.blocks("Maxon Cinema", list: ["Max"]) && !Zen.blocks("Notes", list: []))
    check("zen: the state file round trips with its task, and a missing one is off", { () -> Bool in
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-zen-\(UUID().uuidString)/state.json")
        defer { try? FileManager.default.removeItem(at: f.deletingLastPathComponent()) }
        guard !Zen.read(f).on else { return false }
        let s = Zen.State(on: true, task: "ACT prep", allow: ["wiley.com"], music: true)
        Zen.write(f, s)
        let back = Zen.read(f)
        Zen.write(f, Zen.State())
        return back == s && Zen.read(f) == Zen.State()
    }())
    check("zen: its file is in a folder of its own", Zen.file.path.hasSuffix("/Application Support/DeskZen/state.json"))
    check("zen advice: JSON is found in the reply and cleaned; anything else is nil", { () -> Bool in
        let a = ZenAdvisor.parse("Sure!\n{\"sites\": [\"https://www.Wiley.com/act\", \"act.org\", \"not a site\"], \"apps\": [\"Preview\", \"\"]}\n")
        return a == ZenAdvisor.Advice(sites: ["wiley.com", "act.org"], apps: ["Preview"]) && ZenAdvisor.parse("no json here") == nil && ZenAdvisor.parse("{\"sites\": []}") == nil
    }())
    check("auto-hide: popovers, menus, the launcher and titled windows hold the strip; typing helpers do not", StripController.holdsStripOpen(className: "_NSPopoverWindow", titled: false) && StripController.holdsStripOpen(className: "NSMenuWindowManagerWindow", titled: false) && StripController.holdsStripOpen(className: "Ledge.LauncherPanel", titled: false) && StripController.holdsStripOpen(className: "NSWindow", titled: true) && !StripController.holdsStripOpen(className: "TUINSWindow", titled: false) && !StripController.holdsStripOpen(className: "NSToolTipPanel", titled: false))
    check("popover guard: the click that closed a tile does not reopen it, but any other tile opens at once", { () -> Bool in
        let a = UUID(), b = UUID()
        PopGuard.closed(a)
        let sameBlocked = !PopGuard.canOpen(a), otherOpens = PopGuard.canOpen(b)
        PopGuard.closedAt = Date(timeIntervalSinceNow: -1)
        return sameBlocked && otherOpens && PopGuard.canOpen(a)
    }())
    check("launcher search: name start, word start, initials, anywhere; nothing else", AppCatalog.rank("goo", name: "Google Chrome") == 0 && AppCatalog.rank("chr", name: "Google Chrome") == 1 && AppCatalog.rank("gc", name: "Google Chrome") == 2 && AppCatalog.rank("ogle", name: "Google Chrome") == 3 && AppCatalog.rank("xyz", name: "Google Chrome") == nil)
    check("launcher search: best match first", AppCatalog.search("no", in: [AppEntry(path: "/a", name: "Xcode Notes", kind: ""), AppEntry(path: "/b", name: "Notes", kind: ""), AppEntry(path: "/c", name: "Keynote", kind: "")]).map(\.name) == ["Notes", "Xcode Notes", "Keynote"])
    check("launcher kinds read as words", AppCatalog.kindLabel("public.app-category.developer-tools") == "Developer Tools" && AppCatalog.kindLabel(nil) == "Other")
    check("launcher finds the system's apps", AppCatalog.scan(roots: ["/System/Applications"]).contains { $0.name == "Calculator" })
    check("sums: answered with the usual order; not a sum is nil", Sum.answer("24*18") == "432" && Sum.answer("2+3*4") == "14" && Sum.answer("(2+3)*4") == "20" && Sum.answer("7/2") == "3.5" && Sum.answer("-3+5") == "2" && Sum.answer("42") == nil && Sum.answer("1/0") == nil && Sum.answer("2+") == nil && Sum.answer("notes") == nil)
    check("clipboard: newest first, no repeats", ClipboardHistory.adding("b", to: ["a", "b", "c"]) == ["b", "a", "c"])
    check("clipboard: keeps at most the limit", ClipboardHistory.adding("x", to: (0..<40).map(String.init)).count == ClipboardHistory.limit)
    check("weather: codes map to a symbol and a word", Weather.look(0).word == "Clear" && Weather.look(63).symbol == "cloud.rain" && Weather.look(nil).word == "Weather")
    check("system: processor ticks are readable", SystemStats.cpuTicks().map { $0.total >= $0.busy } ?? false)
    check("system: memory use is a share", SystemStats.memoryUsed().map { $0 > 0 && $0 <= 1 } ?? false)
    check("pinned: an app is an app, a folder is not", Pinned(path: "/System/Applications/Notes.app").isApp && !Pinned(path: "/tmp").isApp)
    check("folder list: newest first, hidden files left out", { () -> Bool in
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-selftest-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for (name, age) in [("old.txt", -100.0), ("new.txt", -1.0), (".hidden", 0.0)] {
            let u = dir.appendingPathComponent(name)
            FileManager.default.createFile(atPath: u.path, contents: Data())
            try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: age)], ofItemAtPath: u.path)
        }
        return FolderList.contents(of: dir).map { URL(fileURLWithPath: $0).lastPathComponent } == ["new.txt", "old.txt"]
    }())
    exit(failed == 0 ? 0 : 1)
}

// `Ledge --advise "ACT prep"`: ask Claude what a task needs and print it (to check that part on its own).
if let i = args.firstIndex(of: "--advise"), args.indices.contains(i + 1) {
    ZenAdvisor.suggest(task: args[i + 1]) { advice in
        print(advice.map { "sites: \($0.sites)\napps: \($0.apps)" } ?? "no advice")
        exit(advice == nil ? 1 : 0)
    }
    RunLoop.main.run()
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
