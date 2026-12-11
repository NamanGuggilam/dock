import AppKit
import Combine

/// Zen: one switch for the whole desktop. Ledge keeps the state in a small file and tells every app that listens
/// (Lumen, NotchPad) with a distributed notification; each app then quiets itself. Ledge's own part: the strip shows
/// only what helps you work, and distracting apps are closed and kept closed.
///
/// The contract the other apps follow:
/// - `~/Library/Application Support/Zen/state.json`: `{"on": true, "since": <epoch ms>}` (missing = off).
/// - Distributed notification `com.naman.zen.changed` whenever it changes (no payload: re-read the file).
final class Zen: ObservableObject {
    static let shared = Zen()
    static let notification = Notification.Name("com.naman.zen.changed")
    static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Zen/state.json")

    @Published private(set) var on = false
    private var bag = Set<AnyCancellable>()

    private init() {
        on = Zen.read(Zen.file)
        // Another app (Lumen has its own Zen command) may flip it.
        DistributedNotificationCenter.default().publisher(for: Zen.notification).receive(on: RunLoop.main).sink { [weak self] _ in self?.sync() }.store(in: &bag)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification).sink { [weak self] note in
            guard let self, self.on, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self.close(app)
        }.store(in: &bag)
        if on { closeDistractions() }
    }

    func toggle() { set(!on) }

    func set(_ value: Bool) {
        guard value != on else { return }
        Zen.write(Zen.file, on: value)
        DistributedNotificationCenter.default().postNotificationName(Zen.notification, object: nil, userInfo: nil, deliverImmediately: true)
        apply(value)
    }

    private func sync() {
        let value = Zen.read(Zen.file)
        if value != on { apply(value) }
    }

    private func apply(_ value: Bool) {
        on = value
        Store.shared.objectWillChange.send()  // the strip's tiles depend on it
        if value { closeDistractions() }
    }

    private func closeDistractions() {
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular { close(app) }
    }

    private func close(_ app: NSRunningApplication) {
        guard let name = app.localizedName, Zen.blocks(name, list: Store.shared.config.zenApps), app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        app.terminate()
    }

    /// Does the list close an app of this name? A list entry matches the whole name or a whole word of it, so "TV"
    /// closes "TV" and "Apple TV" but not "Activity Monitor".
    static func blocks(_ name: String, list: [String]) -> Bool {
        let words = name.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        return list.contains { entry in
            let e = entry.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            guard !e.isEmpty, e.count <= words.count else { return false }
            return (0...(words.count - e.count)).contains { Array(words[$0..<($0 + e.count)]) == e }
        }
    }

    static func read(_ file: URL) -> Bool {
        guard let data = try? Data(contentsOf: file), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return obj["on"] as? Bool ?? false
    }

    static func write(_ file: URL, on: Bool) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let obj: [String: Any] = ["on": on, "since": Int(Date().timeIntervalSince1970 * 1000)]
        if let data = try? JSONSerialization.data(withJSONObject: obj) { try? data.write(to: file, options: .atomic) }
    }
}
