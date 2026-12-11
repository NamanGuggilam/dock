import AppKit

/// Ledge takes the Dock's place: the Mac's own Dock is kept out of the way by making it auto-hide with a very long
/// delay (macOS has no switch to remove it). What the settings were before is remembered and put back when you turn
/// this off or quit Ledge.
enum DockControl {
    private static let dock = "com.apple.dock"
    private static let backupKey = "dockBackup"
    /// Seconds the pointer must rest at the screen edge before the Mac's Dock shows: effectively never.
    private static let delay = 1000.0

    static var hidden: Bool { UserDefaults.standard.dictionary(forKey: backupKey) != nil }

    static func hide() {
        guard !hidden else { return }
        let d = UserDefaults(suiteName: dock)
        var backup: [String: Any] = [:]
        if let v = d?.object(forKey: "autohide") { backup["autohide"] = v }
        if let v = d?.object(forKey: "autohide-delay") { backup["autohide-delay"] = v }
        UserDefaults.standard.set(backup, forKey: backupKey)
        run("/usr/bin/defaults", ["write", dock, "autohide", "-bool", "true"])
        run("/usr/bin/defaults", ["write", dock, "autohide-delay", "-float", String(delay)])
        run("/usr/bin/killall", ["Dock"])
    }

    static func restore() {
        guard let backup = UserDefaults.standard.dictionary(forKey: backupKey) else { return }
        if let v = backup["autohide"] as? Bool { run("/usr/bin/defaults", ["write", dock, "autohide", "-bool", v ? "true" : "false"]) } else { run("/usr/bin/defaults", ["delete", dock, "autohide"]) }
        if let v = backup["autohide-delay"] as? Double { run("/usr/bin/defaults", ["write", dock, "autohide-delay", "-float", String(v)]) } else { run("/usr/bin/defaults", ["delete", dock, "autohide-delay"]) }
        UserDefaults.standard.removeObject(forKey: backupKey)
        UserDefaults.standard.synchronize()
        run("/usr/bin/killall", ["Dock"])
    }

    /// The apps kept in the Mac's Dock, in order (read only), to start Ledge with the same ones.
    static func dockApps() -> [String] {
        let tiles = UserDefaults(suiteName: dock)?.array(forKey: "persistent-apps") as? [[String: Any]] ?? []
        return tiles.compactMap { tile in
            guard let data = tile["tile-data"] as? [String: Any], let file = data["file-data"] as? [String: Any], let s = file["_CFURLString"] as? String, let url = URL(string: s), url.isFileURL else { return nil }
            let path = url.path.hasSuffix("/") ? String(url.path.dropLast()) : url.path
            return FileManager.default.fileExists(atPath: path) ? path : nil
        }
    }

    private static func run(_ tool: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }
}
