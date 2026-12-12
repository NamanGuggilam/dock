import AppKit
import Combine
import ServiceManagement
import SwiftUI

typealias SwiftUIEdge = SwiftUI.Edge

/// Which screen edge a pinned dock sits on.
enum Edge: String, Codable, CaseIterable {
    case left, right, top, bottom
    var vertical: Bool { self == .left || self == .right }
    var label: String { rawValue.capitalized }
    /// The side a tile's popover opens towards: away from the screen edge.
    var popoverEdge: SwiftUIEdge {
        switch self {
        case .left: return .trailing
        case .right: return .leading
        case .top: return .bottom
        case .bottom: return .top
        }
    }
}

/// What a dock is made of.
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

/// What a dock does when the pointer is elsewhere.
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

/// Where along its edge a pinned dock sits.
enum Align: String, Codable, CaseIterable {
    case start, center, end
    var label: String { rawValue.capitalized }
}

/// One thing on a dock: a widget (by its id in the widget catalogue), an app, a folder or a web link.
struct DockItem: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case widget, app, folder, link }
    var id = UUID()
    var kind: Kind = .widget
    /// The widget id, the app's or folder's path, or the link's address.
    var value = ""
    /// A link's name.
    var title = ""

    static func widget(_ id: String) -> DockItem { DockItem(kind: .widget, value: id) }
    static func app(_ path: String) -> DockItem { DockItem(kind: .app, value: path) }
    static func folder(_ path: String) -> DockItem { DockItem(kind: .folder, value: path) }
}

/// How a dock looks. Each dock has its own.
struct DockStyle: Codable, Equatable {
    var backdrop: Backdrop = .glass
    /// Colour washed over the glass (or the solid colour), as #RRGGBB; empty for none.
    var tint = ""
    var tintStrength = 0.35
    /// Tile edge in points, the gap between tiles, the padding round them (the bar's thickness) and the corner.
    var tile = 58.0
    var gap = 6.0
    var pad = 8.0
    var radius = 22.0

    var tintColor: Color? { Color(hex: tint) }

    /// Liquid Glass with a black wash: see-through and dark, like NotchPad's card.
    static let darkGlass = DockStyle(backdrop: .glass, tint: "#000000", tintStrength: 0.5)

    /// A dark dock (a dark colour washed on strongly enough): what sits on it is drawn light.
    var isDark: Bool {
        let h = tint.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard h.count == 6, let v = UInt32(h, radix: 16), tintStrength >= 0.3 else { return false }
        let luma = 0.299 * Double((v >> 16) & 0xFF) + 0.587 * Double((v >> 8) & 0xFF) + 0.114 * Double(v & 0xFF)
        return luma < 80
    }

    /// Ready-made looks (the Style tab's "Theme").
    static let themes: [(name: String, style: DockStyle)] = [
        ("Liquid Glass", DockStyle()),
        ("Dark Glass", DockStyle.darkGlass),
        ("Clear", DockStyle(backdrop: .clearGlass)),
        ("Dark", DockStyle(backdrop: .solid, tint: "#15161C", tintStrength: 0.92)),
        ("Light", DockStyle(backdrop: .solid, tint: "#F4F4F6", tintStrength: 0.9)),
        ("Pink", DockStyle(backdrop: .solid, tint: "#FF8AD8", tintStrength: 0.85)),
        ("Neon", DockStyle(backdrop: .glass, tint: "#39FF88", tintStrength: 0.45)),
        ("Ocean", DockStyle(backdrop: .glass, tint: "#3D8BFF", tintStrength: 0.4)),
    ]
}

/// A dock: its own items, look, place and behaviour. The first one ("main") takes the Mac Dock's place.
struct Dock: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = "Dock"
    var visible = true
    /// The dock that replaces the Mac's own (cannot be deleted).
    var main = false
    var items: [DockItem] = []
    var style = DockStyle()
    /// Pinned to a screen edge, or floating wherever it was dragged.
    var floating = false
    var edge: Edge = .bottom
    var align: Align = .center
    /// A floating dock's direction, and where its bottom-left corner is (screen points; nil until placed).
    var vertical = false
    var x: Double?
    var y: Double?
    var rest: Rest = .shown
    var aboveWindows = true
    /// Also show running apps that are not on it (as the Mac's Dock does).
    var showRunning = false

    /// The strip of open apps along the top of the screen: nothing kept on it, only what is running, each a
    /// click away (the first step of the owner's anchored strip, 2026-12-12). Slim, dark glass, always visible.
    static var appsStrip: Dock {
        var style = DockStyle.darkGlass
        style.tile = 38
        style.gap = 5
        style.pad = 6
        style.radius = 19
        return Dock(name: "Open apps", items: [], style: style, floating: false, edge: .top, align: .center, rest: .shown, aboveWindows: true, showRunning: true)
    }

    var isVertical: Bool { floating ? vertical : edge.vertical }
    var placeLabel: String { floating ? "Floating · \(vertical ? "Vertical" : "Horizontal")" : "Pinned · \(edge.label)" }
}

struct Config: Codable {
    /// 3: several docks, each with its own items and look. 4: the two floating starter docks are gone (owner did not
    /// want them); more docks are added by hand in the Dock Manager.
    var version = 9
    var docks: [Dock] = []
    /// Favourite apps (the Apps button and the launcher show them first).
    var favourites: [String] = []
    /// Keep the Mac's own Dock out of the way while Ledge runs.
    var replaceDock = true
    /// Command-Space opens the launcher (Spotlight's shortcut is switched off while Ledge runs).
    var commandSpace = true
    /// Show the counts apps put on their Dock icon (needs Accessibility permission).
    var badges = false
    /// Zen: apps whose name contains one of these are closed while Zen is on.
    var zenApps: [String] = Config.defaultZenApps
    /// Zen with a task: ask Claude which sites and apps the task needs.
    var zenAsk = true
    /// Zen: dim everything but the window you are working in.
    var zenDim = true
    /// Ask for the day's plan the first time the Mac is used each morning.
    var morningPlan = true
    var shelf: [String] = []
    /// Weather: off until you type a city (that is the only thing sent to the weather service).
    var city = ""
    var latitude: Double?
    var longitude: Double?
    /// A short note kept by the Note widget.
    var note = ""
    /// Folders research mode can work in (the first is the default).
    var researchFolders: [String] = Config.defaultResearchFolders()

    static let defaultZenApps = ["Crunchyroll", "Netflix", "Hulu", "Disney", "Prime Video", "Max", "Twitch", "YouTube", "TikTok", "TV", "Steam", "Discord"]
    /// Your research projects, if they are where they usually are.
    static func defaultResearchFolders() -> [String] {
        ["ER-EPR", "tda-normal-forms", "tda-sweep"].map { NSHomeDirectory() + "/projects/" + $0 }.filter { FileManager.default.fileExists(atPath: $0) }
    }
    static let mainWidgets = ["apps", "open", "minimized", "zen", "clock", "weather", "calculator", "system", "clipboard", "awake", "shelf"]

    /// A first set of docks: the main one at the bottom, a flip clock and a music dock floating at the top.
    static func starting(favourites: [String], downloads: String) -> Config {
        var c = Config()
        c.favourites = favourites
        var main = Dock(name: "Main", main: true, rest: .hide)
        main.items = mainWidgets.map(DockItem.widget) + [.folder(downloads), .widget("trash"), .widget("settings")]
        c.docks = [main]
        return c
    }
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

/// Reading saved settings so that anything a newer build added takes its default, and settings from the earlier
/// single-dock builds become docks.
enum ConfigCodec {
    /// A dock with both the Clock and the Weather tile gets the one long tile in place of the first of them
    /// (version 5). A dock with only one of them is left alone.
    static func joinClockAndWeather(_ items: [DockItem]) -> [DockItem] {
        func isWidget(_ item: DockItem, _ id: String) -> Bool { item.kind == .widget && item.value == id }
        guard let first = items.firstIndex(where: { isWidget($0, "clock") || isWidget($0, "weather") }), items.contains(where: { isWidget($0, "clock") }), items.contains(where: { isWidget($0, "weather") }), !items.contains(where: { isWidget($0, "today") }) else { return items }
        var out = items
        out[first] = .widget("today")
        return out.enumerated().filter { $0.offset == first || !(isWidget($0.element, "clock") || isWidget($0.element, "weather")) }.map { $0.element }
    }

    static func decode(_ data: Data, dockApps: () -> [String] = { [] }) -> Config? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let version = obj["version"] as? Int ?? 1
        return version >= 3 ? current(obj) : legacy(obj, dockApps: dockApps())
    }

    private static func json<T: Encodable>(_ v: T) -> [String: Any] {
        ((try? JSONSerialization.jsonObject(with: JSONEncoder().encode(v))) as? [String: Any]) ?? [:]
    }

    /// Missing keys take their defaults at every level (settings, each dock, its style, each item).
    private static func current(_ obj: [String: Any]) -> Config? {
        var top = json(Config()).merging(obj) { _, new in new }
        let dockDefaults = json(Dock()), styleDefaults = json(DockStyle()), itemDefaults = json(DockItem())
        top["docks"] = (obj["docks"] as? [[String: Any]] ?? []).map { d -> [String: Any] in
            var dock = dockDefaults.merging(d) { _, new in new }
            dock["style"] = styleDefaults.merging(d["style"] as? [String: Any] ?? [:]) { _, new in new }
            dock["items"] = (d["items"] as? [[String: Any]] ?? []).map { itemDefaults.merging($0) { _, new in new } }
            return dock
        }
        guard let data = try? JSONSerialization.data(withJSONObject: top), var c = try? JSONDecoder().decode(Config.self, from: data) else { return nil }
        if (obj["version"] as? Int ?? 3) < 4 {
            // Version 3 came with a floating Clock dock and a Music dock: remove them.
            c.docks.removeAll { !$0.main && $0.floating && ["Clock", "Music"].contains($0.name) }
            c.version = 4
        }
        if (obj["version"] as? Int ?? 3) < 5 {
            for i in c.docks.indices { c.docks[i].items = ConfigCodec.joinClockAndWeather(c.docks[i].items) }
            c.version = 5
        }
        if (obj["version"] as? Int ?? 3) < 6 {
            // The Claude bar has the clipboard and opens the dock's settings, and the shelf was not earning its
            // place: those three tiles leave the main dock (they are still in the widget list).
            for i in c.docks.indices where c.docks[i].main { c.docks[i].items.removeAll { $0.kind == .widget && ["clipboard", "shelf", "settings"].contains($0.value) } }
            c.version = 6
        }
        if (obj["version"] as? Int ?? 3) < 7 {
            // The Claude bar works out sums: the Calculator tile leaves the main dock too (still in the widget list).
            for i in c.docks.indices where c.docks[i].main { c.docks[i].items.removeAll { $0.kind == .widget && $0.value == "calculator" } }
            c.version = 7
        }
        if (obj["version"] as? Int ?? 3) < 8 {
            // Dark Liquid Glass (owner's choice): docks still on plain glass turn dark; coloured and solid ones stay.
            for i in c.docks.indices where [.glass, .clearGlass].contains(c.docks[i].style.backdrop) && c.docks[i].style.tint.isEmpty {
                c.docks[i].style.backdrop = .glass
                c.docks[i].style.tint = DockStyle.darkGlass.tint
                c.docks[i].style.tintStrength = DockStyle.darkGlass.tintStrength
            }
            c.version = 8
        }
        if (obj["version"] as? Int ?? 3) < 9 {
            // The day plan gets its tile on the main dock, beside the clock and weather (or at the end of the widgets).
            for i in c.docks.indices where c.docks[i].main && !c.docks[i].items.contains(where: { $0.kind == .widget && $0.value == "plan" }) {
                let at = c.docks[i].items.firstIndex { $0.kind == .widget && ["today", "clock"].contains($0.value) }.map { $0 + 1 }
                    ?? (c.docks[i].items.lastIndex { $0.kind == .widget && !["trash", "settings"].contains($0.value) }.map { $0 + 1 } ?? 0)
                c.docks[i].items.insert(.widget("plan"), at: at)
            }
            c.version = 9
        }
        return c
    }

    /// The single-dock builds: one strip with a list of hidden tiles and "pinned" apps and folders.
    private static func legacy(_ o: [String: Any], dockApps: [String]) -> Config {
        let pinned = (o["pinned"] as? [[String: Any]] ?? []).compactMap { $0["path"] as? String }
        let apps = pinned.filter { $0.hasSuffix(".app") }, folders = pinned.filter { !$0.hasSuffix(".app") }
        var c = Config()
        var favourites: [String] = []
        for path in ["/System/Library/CoreServices/Finder.app"] + dockApps + apps where !favourites.contains(path) { favourites.append(path) }
        c.favourites = favourites
        for key in ["replaceDock", "commandSpace", "badges", "zenAsk"] {
            guard let v = o[key] as? Bool else { continue }
            switch key {
            case "replaceDock": c.replaceDock = v
            case "commandSpace": c.commandSpace = v
            case "badges": c.badges = v
            default: c.zenAsk = v
            }
        }
        c.zenApps = o["zenApps"] as? [String] ?? c.zenApps
        c.shelf = o["shelf"] as? [String] ?? []
        c.city = o["city"] as? String ?? ""
        c.latitude = o["latitude"] as? Double
        c.longitude = o["longitude"] as? Double

        let hidden = Set(o["hidden"] as? [String] ?? [])
        var main = Dock(name: "Main", main: true)
        main.items = Config.mainWidgets.filter { !hidden.contains($0) }.map(DockItem.widget)
        if (o["appsOnStrip"] as? String ?? "none") != "none" { main.items += favourites.map(DockItem.app) }
        main.showRunning = (o["appsOnStrip"] as? String) == "all"
        main.items += folders.map(DockItem.folder)
        if !hidden.contains("trash") { main.items.append(.widget("trash")) }
        if !hidden.contains("settings") { main.items.append(.widget("settings")) }
        main.edge = Edge(rawValue: o["edge"] as? String ?? "") ?? .bottom
        main.align = Align(rawValue: o["align"] as? String ?? "") ?? .center
        main.rest = Rest(rawValue: o["rest"] as? String ?? "") ?? .hide
        main.aboveWindows = o["aboveWindows"] as? Bool ?? true
        main.style.backdrop = Backdrop(rawValue: o["backdrop"] as? String ?? "") ?? .glass
        main.style.tint = o["tint"] as? String ?? ""
        main.style.tintStrength = o["tintStrength"] as? Double ?? main.style.tintStrength
        main.style.tile = o["tile"] as? Double ?? main.style.tile
        main.style.gap = o["gap"] as? Double ?? main.style.gap
        main.style.radius = o["radius"] as? Double ?? main.style.radius
        c.docks = [main]
        return c
    }
}

/// Everything Ledge shows and remembers. Saved to UserDefaults on every change.
final class Store: ObservableObject {
    static let shared = Store()
    private static let key = "config"

    @Published var config: Config { didSet { save() } }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Store.key), let c = ConfigCodec.decode(data, dockApps: DockControl.dockApps), !c.docks.isEmpty {
            config = c
        } else {
            let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].path
            config = Config.starting(favourites: ["/System/Library/CoreServices/Finder.app"] + DockControl.dockApps(), downloads: downloads)
        }
        // Once: the strip of open apps along the top. Removing it in the Dock Manager keeps it gone.
        if !UserDefaults.standard.bool(forKey: "appsStripAdded") {
            UserDefaults.standard.set(true, forKey: "appsStripAdded")
            if !config.docks.contains(where: { $0.name == Dock.appsStrip.name }) { config.docks.append(Dock.appsStrip) }
        }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(config) { UserDefaults.standard.set(data, forKey: Store.key) }
    }

    /// LEDGE_SHOWN=1 (for looking at it while building): docks never hide in this run, whatever their setting.
    static let forceShown = ProcessInfo.processInfo.environment["LEDGE_SHOWN"] != nil

    // ── Docks ──────────────────────────────────────────────────────────────
    func dock(_ id: UUID) -> Dock? { config.docks.first { $0.id == id } }
    var mainDock: Dock? { config.docks.first { $0.main } }

    func update(_ id: UUID, _ change: (inout Dock) -> Void) {
        guard let i = config.docks.firstIndex(where: { $0.id == id }) else { return }
        var d = config.docks[i]
        change(&d)
        if d != config.docks[i] { config.docks[i] = d }
    }

    @discardableResult func addDock(name: String = "", items: [DockItem] = [], floating: Bool = true) -> UUID {
        let d = Dock(name: name.isEmpty ? "Dock \(config.docks.count + 1)" : name, items: items, floating: floating)
        config.docks.append(d)
        return d.id
    }

    func removeDock(_ id: UUID) { config.docks.removeAll { $0.id == id && !$0.main } }

    /// What a dock draws now. In Zen the main dock keeps only its working widgets.
    func items(of dock: Dock) -> [DockItem] {
        guard Zen.shared.on, dock.main else { return dock.items }
        return dock.items.filter { $0.kind == .widget && Store.zenKeep.contains($0.value) }
    }
    static let zenKeep: Set<String> = ["research", "apps", "open", "minimized", "zen", "clock", "today", "flipClock", "secondsClock", "date", "calculator", "nowPlaying", "note", "stopwatch", "settings"]

    func addItem(_ item: DockItem, to id: UUID) {
        update(id) { d in
            if item.kind == .widget, d.items.contains(where: { $0.kind == .widget && $0.value == item.value }) { return }
            if item.kind != .widget, d.items.contains(where: { $0.kind == item.kind && $0.value == item.value }) { return }
            // Keep the Trash and the Settings button at the end, where they are expected.
            let tail = d.items.lastIndex { !($0.kind == .widget && ["trash", "settings"].contains($0.value)) }.map { $0 + 1 } ?? 0
            d.items.insert(item, at: ["trash", "settings"].contains(item.value) ? d.items.count : tail)
        }
    }

    func removeItem(_ item: UUID, from id: UUID) { update(id) { $0.items.removeAll { $0.id == item } } }

    func moveItem(_ item: UUID, in id: UUID, by offset: Int) {
        update(id) { d in
            guard let i = d.items.firstIndex(where: { $0.id == item }), d.items.indices.contains(i + offset) else { return }
            d.items.swapAt(i, i + offset)
        }
    }

    /// Files dropped on a dock: apps and folders go on it, anything else on the shelf.
    func add(urls: [URL], to id: UUID) {
        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if url.pathExtension == "app" { addItem(.app(url.path), to: id) } else if isDir.boolValue { addItem(.folder(url.path), to: id) } else { addToShelf([url]) }
        }
    }

    func addToShelf(_ urls: [URL]) {
        for url in urls where !config.shelf.contains(url.path) { config.shelf.insert(url.path, at: 0) }
        if config.shelf.count > 40 { config.shelf = Array(config.shelf.prefix(40)) }
    }

    // ── Favourite apps ─────────────────────────────────────────────────────
    func isFavourite(_ path: String) -> Bool { config.favourites.contains(path) }
    func setFavourite(_ path: String, _ on: Bool) {
        if on { if !isFavourite(path) { config.favourites.append(path) } } else { config.favourites.removeAll { $0 == path } }
    }
    func moveFavourite(_ path: String, by offset: Int) {
        guard let i = config.favourites.firstIndex(of: path), config.favourites.indices.contains(i + offset) else { return }
        config.favourites.swapAt(i, i + offset)
    }

    // ── App-wide switches ──────────────────────────────────────────────────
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
