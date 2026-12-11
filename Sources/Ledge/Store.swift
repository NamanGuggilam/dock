import AppKit
import Combine
import ServiceManagement

/// Which screen edge the strip sits on.
enum Edge: String, Codable, CaseIterable {
    case left, right, top, bottom
    var vertical: Bool { self == .left || self == .right }
    var label: String { rawValue.capitalized }
}

enum TileSize: String, Codable, CaseIterable {
    case small, medium, large
    var points: CGFloat { self == .small ? 46 : self == .medium ? 58 : 70 }
    var label: String { rawValue.capitalized }
}

/// The built-in tiles, in the order they are drawn.
enum Widget: String, Codable, CaseIterable {
    case clock, weather, pomodoro, system, clipboard, awake, shelf, trash
    var label: String {
        switch self {
        case .clock: return "Clock"
        case .weather: return "Weather"
        case .pomodoro: return "Focus timer"
        case .system: return "System"
        case .clipboard: return "Clipboard"
        case .awake: return "Keep awake"
        case .shelf: return "File shelf"
        case .trash: return "Trash"
        }
    }
}

/// An app or a folder you put on the strip.
struct Pinned: Codable, Identifiable, Equatable {
    var id = UUID()
    var path: String
    var url: URL { URL(fileURLWithPath: path) }
    var isApp: Bool { path.hasSuffix(".app") }
    var name: String { FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "") }
}

struct Config: Codable {
    /// 2: Ledge takes the Dock's place (bottom edge, the Dock's own apps, the Mac's Dock kept hidden).
    var version = 2
    var edge: Edge = .bottom
    /// Keep the Mac's own Dock out of the way while Ledge runs.
    var replaceDock = true
    var size: TileSize = .medium
    var aboveWindows = true
    var hidden: [Widget] = []
    var pinned: [Pinned] = []
    var shelf: [String] = []
    var focusMinutes = 25
    var breakMinutes = 5
    /// Weather: off until you type a city (that is the only thing sent to the weather service).
    var city: String = ""
    var latitude: Double?
    var longitude: Double?
}

/// Everything the strip shows and remembers. Saved to UserDefaults on every change.
final class Store: ObservableObject {
    static let shared = Store()
    private static let key = "config"

    @Published var config: Config { didSet { save() } }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Store.key), var c = try? JSONDecoder().decode(Config.self, from: data) {
            if (try? JSONDecoder().decode(Versioned.self, from: data))?.version == nil {
                // Saved by the first build (a strip at the side): become the Dock. The apps of the Mac's Dock come
                // first, then whatever was pinned already.
                c.version = 2
                c.edge = .bottom
                c.replaceDock = true
                c.pinned = Store.startingPins(keeping: c.pinned)
            }
            config = c
        } else {
            config = Config()
            config.pinned = Store.startingPins(keeping: [Pinned(path: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].path)])
        }
        save()
    }

    private struct Versioned: Decodable { let version: Int? }

    /// Finder, then the apps of the Mac's Dock, then `keeping` (without repeats).
    static func startingPins(keeping: [Pinned]) -> [Pinned] {
        var out: [Pinned] = []
        for path in ["/System/Library/CoreServices/Finder.app"] + DockControl.dockApps() + keeping.map(\.path) where !out.contains(where: { $0.path == path }) {
            out.append(Pinned(path: path))
        }
        return out
    }

    private func save() {
        if let data = try? JSONEncoder().encode(config) { UserDefaults.standard.set(data, forKey: Store.key) }
    }

    /// The live tiles at the start of the strip (the Trash is drawn at the very end, like the Dock's).
    var widgets: [Widget] { Widget.allCases.filter { $0 != .trash && !config.hidden.contains($0) } }
    var showsTrash: Bool { !config.hidden.contains(.trash) }
    var pinnedApps: [Pinned] { config.pinned.filter(\.isApp) }
    var pinnedFolders: [Pinned] { config.pinned.filter { !$0.isApp } }

    func toggle(_ w: Widget) {
        if let i = config.hidden.firstIndex(of: w) { config.hidden.remove(at: i) } else { config.hidden.append(w) }
    }

    /// Files dropped on the strip: apps and folders are pinned, anything else goes on the shelf.
    func add(urls: [URL]) {
        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if url.pathExtension == "app" || isDir.boolValue {
                if !config.pinned.contains(where: { $0.path == url.path }) { config.pinned.append(Pinned(path: url.path)) }
            } else {
                addToShelf([url])
            }
        }
    }

    func addToShelf(_ urls: [URL]) {
        for url in urls where !config.shelf.contains(url.path) { config.shelf.insert(url.path, at: 0) }
        if config.shelf.count > 40 { config.shelf = Array(config.shelf.prefix(40)) }
    }

    func unpin(_ p: Pinned) { config.pinned.removeAll { $0.id == p.id } }

    /// Move an app among the apps, or a folder among the folders.
    func move(_ p: Pinned, by offset: Int) {
        let group = config.pinned.filter { $0.isApp == p.isApp }
        guard let gi = group.firstIndex(of: p), group.indices.contains(gi + offset), let i = config.pinned.firstIndex(of: p), let j = config.pinned.firstIndex(of: group[gi + offset]) else { return }
        config.pinned.swapAt(i, j)
    }

    func pin(path: String) {
        if !config.pinned.contains(where: { $0.path == path }) { config.pinned.append(Pinned(path: path)) }
    }

    func setReplaceDock(_ on: Bool) {
        config.replaceDock = on
        if on { DockControl.hide() } else { DockControl.restore() }
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do { if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { NSSound.beep() }
            objectWillChange.send()
        }
    }
}
