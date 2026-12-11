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
    case clock, weather, pomodoro, system, clipboard, awake, shelf
    var label: String {
        switch self {
        case .clock: return "Clock"
        case .weather: return "Weather"
        case .pomodoro: return "Focus timer"
        case .system: return "System"
        case .clipboard: return "Clipboard"
        case .awake: return "Keep awake"
        case .shelf: return "File shelf"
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
    var edge: Edge = .left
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
        if let data = UserDefaults.standard.data(forKey: Store.key), let c = try? JSONDecoder().decode(Config.self, from: data) {
            config = c
        } else {
            config = Config()
            // A first strip is more useful with something on it: the apps most people open.
            for path in ["/System/Applications/Notes.app", "/System/Applications/Calendar.app", "/System/Applications/Utilities/Terminal.app"] where FileManager.default.fileExists(atPath: path) {
                config.pinned.append(Pinned(path: path))
            }
            config.pinned.append(Pinned(path: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].path))
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(config) { UserDefaults.standard.set(data, forKey: Store.key) }
    }

    var widgets: [Widget] { Widget.allCases.filter { !config.hidden.contains($0) } }
    var tileCount: Int { widgets.count + config.pinned.count }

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

    func move(_ p: Pinned, by offset: Int) {
        guard let i = config.pinned.firstIndex(of: p) else { return }
        let j = i + offset
        guard config.pinned.indices.contains(j) else { return }
        config.pinned.swapAt(i, j)
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do { if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { NSSound.beep() }
            objectWillChange.send()
        }
    }
}
