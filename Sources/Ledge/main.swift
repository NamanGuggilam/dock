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

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
