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

    /// The Dock settings Ledge changes, and what it sets them to. `no-bouncing`: with its Dock hidden, an app asking
    /// for attention would make the hidden Dock poke its icon up from the screen edge over and over, with nothing
    /// there to click to stop it; Ledge shows launching and badges itself instead.
    private static let wanted: [(key: String, args: [String])] = [
        ("autohide", ["-bool", "true"]),
        ("autohide-delay", ["-float", String(delay)]),
        ("no-bouncing", ["-bool", "true"]),
    ]

    static func hide() {
        let d = UserDefaults(suiteName: dock)
        var backup = UserDefaults.standard.dictionary(forKey: backupKey) ?? [:]
        var saved = Set(backup["saved"] as? [String] ?? (backup.isEmpty ? [] : ["autohide", "autohide-delay"]))
        var changed = false
        for (key, args) in wanted where !saved.contains(key) {
            // Remember what it was (absent stays absent), once.
            if let v = d?.object(forKey: key) { backup[key] = v }
            saved.insert(key)
            run("/usr/bin/defaults", ["write", dock, key] + args)
            changed = true
        }
        guard changed else { return }
        backup["saved"] = Array(saved)
        UserDefaults.standard.set(backup, forKey: backupKey)
        run("/usr/bin/killall", ["Dock"])
    }

    static func restore() {
        guard let backup = UserDefaults.standard.dictionary(forKey: backupKey) else { return }
        for key in backup["saved"] as? [String] ?? ["autohide", "autohide-delay"] {
            if let v = backup[key] as? Bool, key != "autohide-delay" { run("/usr/bin/defaults", ["write", dock, key, "-bool", v ? "true" : "false"]) }
            else if let v = backup[key] as? Double { run("/usr/bin/defaults", ["write", dock, key, "-float", String(v)]) }
            else { run("/usr/bin/defaults", ["delete", dock, key]) }
        }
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

/// Command-Space belongs to Spotlight. To let it open Ledge's launcher, Spotlight's shortcut is switched off (the
/// same switch as System Settings, Keyboard, Keyboard Shortcuts, Spotlight) and switched back on when you turn the
/// option off or quit Ledge.
enum SpotlightKey {
    private static let domain = "com.apple.symbolichotkeys"
    private static let backupKey = "spotlightKeyWasOn"
    /// 64 is "Show Spotlight search"; its parameters are the key (space), its key code and the Command modifier.
    private static func entry(enabled: Bool) -> String {
        "<dict><key>enabled</key><\(enabled ? "true" : "false")/><key>value</key><dict><key>parameters</key><array><integer>32</integer><integer>49</integer><integer>1048576</integer></array><key>type</key><string>standard</string></dict></dict>"
    }

    static var taken: Bool { UserDefaults.standard.object(forKey: backupKey) != nil }

    static func take() {
        guard !taken else { return }
        let keys = UserDefaults(suiteName: domain)?.dictionary(forKey: "AppleSymbolicHotKeys")
        let wasOn = ((keys?["64"] as? [String: Any])?["enabled"] as? Bool) ?? true
        UserDefaults.standard.set(wasOn, forKey: backupKey)
        guard wasOn else { return }
        write(enabled: false)
    }

    static func giveBack() {
        guard let wasOn = UserDefaults.standard.object(forKey: backupKey) as? Bool else { return }
        UserDefaults.standard.removeObject(forKey: backupKey)
        UserDefaults.standard.synchronize()
        if wasOn { write(enabled: true) }
    }

    private static func write(enabled: Bool) {
        run("/usr/bin/defaults", ["write", domain, "AppleSymbolicHotKeys", "-dict-add", "64", entry(enabled: enabled)])
        // Makes the system re-read its keyboard shortcuts without logging out.
        run("/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings", ["-u"])
    }

    private static func run(_ tool: String, _ args: [String]) {
        guard FileManager.default.isExecutableFile(atPath: tool) else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }
}
