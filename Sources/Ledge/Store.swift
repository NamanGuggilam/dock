import AppKit
import Combine
import ServiceManagement
import SwiftUI

typealias SwiftUIEdge = SwiftUI.Edge

/// Which screen edge the strip sits on.
enum Edge: String, Codable, CaseIterable {
    case left, right, top, bottom
    var vertical: Bool { self == .left || self == .right }
    var label: String { rawValue.capitalized }
}

extension Edge {
    /// The side a tile's popover opens towards: away from the screen edge the strip is on.
    var popoverEdge: SwiftUIEdge {
        switch self {
        case .left: return .trailing
        case .right: return .leading
        case .top: return .bottom
        case .bottom: return .top
        }
    }
}

/// Which apps are drawn on the strip itself (the Apps and Open buttons always hold them all).
enum AppsOnStrip: String, Codable, CaseIterable {
    case none, favourites, all
    var label: String {
        switch self {
        case .none: return "None (use the Apps and Open buttons)"
        case .favourites: return "Favourites"
        case .all: return "Favourites and open apps"
        }
    }
}

/// What the strip is made of.
enum Backdrop: String, Codable, CaseIterable {
    case glass, clearGlass, frosted, solid
    var label: String {
        switch self {
        case .glass: return "Liquid Glass"
        case .clearGlass: return "Liquid Glass, clear"
        case .frosted: return "Frosted"
        case .solid: return "Solid colour"
        }
    }
}

/// What the strip does when the pointer is elsewhere.
enum Rest: String, Codable, CaseIterable {
    case shown, hide, button
    var label: String {
        switch self {
        case .shown: return "Stay visible"
        case .hide: return "Hide (show at the screen edge)"
        case .button: return "Shrink to a button"
        }
    }
}

/// Where along its edge the strip sits.
enum Align: String, Codable, CaseIterable {
    case start, center, end
    var label: String { rawValue.capitalized }
}

/// The built-in tiles, in the order they are drawn.
enum Widget: String, Codable, CaseIterable {
    case apps, open, minimized, zen, clock, weather, pomodoro, calculator, system, clipboard, awake, shelf, trash, settings
    var label: String {
        switch self {
        case .apps: return "Apps (favourites and most used)"
        case .open: return "Open apps"
        case .settings: return "Settings button"
        case .zen: return "Zen"
        case .calculator: return "Calculator"
        case .minimized: return "Minimised windows"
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
    var align: Align = .center
    /// Keep the Mac's own Dock out of the way while Ledge runs.
    var replaceDock = true
    var rest: Rest = .hide
    var appsOnStrip: AppsOnStrip = .none
    var backdrop: Backdrop = .glass
    /// Colour washed over the glass (or the solid colour), as #RRGGBB; empty for none.
    var tint: String = ""
    /// How strong the tint or solid colour is, 0 to 1.
    var tintStrength = 0.35
    /// Tile edge in points, the gap between tiles, and the strip's corner radius.
    var tile = 58.0
    var gap = 6.0
    var radius = 22.0
    var aboveWindows = true
    /// Show the counts apps put on their Dock icon (needs Accessibility permission).
    var badges = false
    /// Command-Space opens the launcher (Spotlight's shortcut is switched off while Ledge runs).
    var commandSpace = true
    /// Zen with a task: ask Claude (the command-line tool on this Mac) which sites and apps the task needs.
    var zenAsk = true
    /// Zen: apps whose name contains one of these are closed while Zen is on.
    var zenApps: [String] = Config.defaultZenApps
    var hidden: [Widget] = []
    /// Favourite apps, and folders.
    var pinned: [Pinned] = []
    var shelf: [String] = []
    var focusMinutes = 25
    var breakMinutes = 5
    /// Weather: off until you type a city (that is the only thing sent to the weather service).
    var city: String = ""
    var latitude: Double?
    var longitude: Double?

    init() {}

    /// Settings saved by an earlier build lack the newer keys: each missing one takes its default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        edge = try c.decodeIfPresent(Edge.self, forKey: .edge) ?? d.edge
        align = try c.decodeIfPresent(Align.self, forKey: .align) ?? d.align
        replaceDock = try c.decodeIfPresent(Bool.self, forKey: .replaceDock) ?? d.replaceDock
        rest = try c.decodeIfPresent(Rest.self, forKey: .rest) ?? d.rest
        appsOnStrip = try c.decodeIfPresent(AppsOnStrip.self, forKey: .appsOnStrip) ?? d.appsOnStrip
        backdrop = (try? c.decodeIfPresent(Backdrop.self, forKey: .backdrop)) ?? d.backdrop
        tint = try c.decodeIfPresent(String.self, forKey: .tint) ?? ""
        tintStrength = try c.decodeIfPresent(Double.self, forKey: .tintStrength) ?? d.tintStrength
        tile = try c.decodeIfPresent(Double.self, forKey: .tile) ?? d.tile
        gap = try c.decodeIfPresent(Double.self, forKey: .gap) ?? d.gap
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? d.radius
        aboveWindows = try c.decodeIfPresent(Bool.self, forKey: .aboveWindows) ?? d.aboveWindows
        badges = try c.decodeIfPresent(Bool.self, forKey: .badges) ?? false
        commandSpace = try c.decodeIfPresent(Bool.self, forKey: .commandSpace) ?? true
        zenAsk = try c.decodeIfPresent(Bool.self, forKey: .zenAsk) ?? true
        zenApps = try c.decodeIfPresent([String].self, forKey: .zenApps) ?? Config.defaultZenApps
        hidden = try c.decodeIfPresent([Widget].self, forKey: .hidden) ?? []
        pinned = try c.decodeIfPresent([Pinned].self, forKey: .pinned) ?? []
        shelf = try c.decodeIfPresent([String].self, forKey: .shelf) ?? []
        focusMinutes = try c.decodeIfPresent(Int.self, forKey: .focusMinutes) ?? d.focusMinutes
        breakMinutes = try c.decodeIfPresent(Int.self, forKey: .breakMinutes) ?? d.breakMinutes
        city = try c.decodeIfPresent(String.self, forKey: .city) ?? ""
        latitude = try c.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try c.decodeIfPresent(Double.self, forKey: .longitude)
    }

    var tintColor: Color? { Color(hex: tint) }

    static let defaultZenApps = ["Crunchyroll", "Netflix", "Hulu", "Disney", "Prime Video", "Max", "Twitch", "YouTube", "TikTok", "TV", "Steam", "Discord"]
}

extension Color {
    /// #RRGGBB, or nil.
    init?(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    var hex: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
}

/// Everything the strip shows and remembers. Saved to UserDefaults on every change.
final class Store: ObservableObject {
    static let shared = Store()
    private static let key = "config"

    @Published var config: Config { didSet { save() } }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Store.key), var c = try? JSONDecoder().decode(Config.self, from: data) {
            if c.version < 2 {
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
    var widgets: [Widget] {
        let all = Widget.allCases.filter { $0 != .trash && $0 != .settings && !config.hidden.contains($0) }
        // Zen: only what helps you work stays on the strip.
        return Zen.shared.on ? all.filter { Store.zenWidgets.contains($0) } : all
    }
    static let zenWidgets: Set<Widget> = [.apps, .minimized, .zen, .clock, .pomodoro, .calculator]
    /// LEDGE_SHOWN=1 (for looking at it while building): never hide in this run, whatever the setting says.
    static let forceShown = ProcessInfo.processInfo.environment["LEDGE_SHOWN"] != nil
    var rest: Rest { Store.forceShown ? .shown : config.rest }
    var showsTrash: Bool { !config.hidden.contains(.trash) && !Zen.shared.on }
    var showsSettings: Bool { !config.hidden.contains(.settings) }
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

    func setCommandSpace(_ on: Bool) {
        config.commandSpace = on
        if on { SpotlightKey.take() } else { SpotlightKey.giveBack() }
        Launcher.shared.registerHotKeys(commandSpace: on)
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
