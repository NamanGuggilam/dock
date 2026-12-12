import AppKit
import SwiftUI

/// The Dock Manager window: the docks on the left, the chosen dock's Items, Style, Position and Behaviour on the
/// right, and Ledge's own settings under "General". (Command-Space then "dock settings", or right-click a dock.)
final class SettingsWindow {
    static let shared = SettingsWindow()
    private var window: NSWindow?
    let model = ManagerModel()

    func show(dock: UUID? = nil) {
        // Open on a dock's Items (the main dock unless one was named), not on General: that is where the tiles
        // are added, removed and reordered.
        if let dock { model.selection = dock } else if window == nil || window?.isVisible == false { model.selection = Store.shared.mainDock?.id }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 620), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Ledge Dock Manager"
            w.isReleasedWhenClosed = false
            // The first click in the window does what it lands on, even while another app is in front.
            w.contentView = FirstClickHostingView(rootView: ManagerView(model: model).environmentObject(Store.shared))
            w.contentMinSize = NSSize(width: 760, height: 520)
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }
}

final class ManagerModel: ObservableObject {
    /// The chosen dock; nil is "General".
    @Published var selection: UUID?
    @Published var tab = 0
}

struct ManagerView: View {
    @ObservedObject var model: ManagerModel
    @EnvironmentObject var store: Store

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 230)
            Divider()
            Group {
                if let id = model.selection, let dock = store.dock(id) { DockEditor(dock: dock, tab: $model.tab) } else { GeneralSettings() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 760, minHeight: 520)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Docks").font(.headline)
                Spacer()
                Menu {
                    Button("Empty Dock") { model.selection = store.addDock() }
                    Button("Clock Dock") { model.selection = store.addDock(name: "Clock", items: [.widget("flipClock")]) }
                    Button("Music Dock") { model.selection = store.addDock(name: "Music", items: [.widget("nowPlaying")]) }
                    Button("Apps Dock") { model.selection = store.addDock(name: "Apps", items: store.config.favourites.prefix(8).map(DockItem.app)) }
                    Button("Copy of the Mac's Dock") { model.selection = store.addDock(name: "Mac Dock", items: (["/System/Library/CoreServices/Finder.app"] + DockControl.dockApps()).map(DockItem.app) + [.widget("trash")]) }
                } label: { Image(systemName: "plus") }
                .menuStyle(.borderlessButton).frame(width: 30).help("Add a dock")
            }
            .padding(.bottom, 4)
            row(title: "General", subtitle: "Ledge's own settings", symbol: "gearshape", selected: model.selection == nil) { model.selection = nil }
            Divider().padding(.vertical, 4)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(store.config.docks) { d in
                        row(title: d.name, subtitle: d.placeLabel, symbol: d.floating ? "rectangle.dashed" : "dock.rectangle", selected: model.selection == d.id, count: d.items.count, visible: d.visible, toggle: { store.update(d.id) { $0.visible.toggle() } }) { model.selection = d.id }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
    }

    private func row(title: String, subtitle: String, symbol: String, selected: Bool, count: Int? = nil, visible: Bool? = nil, toggle: (() -> Void)? = nil, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(subtitle).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let count { Text("\(count)").font(.system(size: 10.5)).foregroundStyle(.tertiary).monospacedDigit() }
            if let visible, let toggle {
                Button(action: toggle) { Image(systemName: visible ? "eye" : "eye.slash").foregroundStyle(visible ? Color.primary : Color.secondary) }.buttonStyle(.plain).help(visible ? "Hide this dock" : "Show this dock")
            }
        }
        .padding(.vertical, 6).padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Color.accentColor.opacity(0.28) : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
    }
}

/// One dock: Items, Style, Position, Behaviour.
struct DockEditor: View {
    let dock: Dock
    @Binding var tab: Int
    @EnvironmentObject var store: Store
    @ViewState private var link = ""

    private func set(_ change: @escaping (inout Dock) -> Void) { store.update(dock.id, change) }
    private func bind<T>(_ path: WritableKeyPath<Dock, T>) -> Binding<T> {
        Binding(get: { dock[keyPath: path] }, set: { v in store.update(dock.id) { $0[keyPath: path] = v } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Name", text: bind(\.name)).textFieldStyle(.plain).font(.title3.weight(.semibold))
                Spacer()
                Text("\(dock.items.count) item\(dock.items.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                if !dock.main { Button(role: .destructive) { store.removeDock(dock.id) } label: { Image(systemName: "trash") }.help("Delete this dock") }
            }
            Picker("", selection: $tab) {
                Text("Items").tag(0)
                Text("Style").tag(1)
                Text("Position").tag(2)
                Text("Behaviour").tag(3)
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 420)
            switch tab {
            case 1: style
            case 2: position
            case 3: behaviour
            default: items
            }
        }
        .padding(16)
    }

    // ── Items ──────────────────────────────────────────────────────────────
    private var items: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("On this dock").font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(dock.items) { item in itemRow(item) }
                        if dock.items.isEmpty { Text("Nothing yet. Add widgets from the right, or apps, folders and links below.").font(.caption).foregroundStyle(.tertiary).padding(8) }
                    }
                }
                HStack {
                    Button("Add App…") { for u in pickFiles(apps: true) { store.addItem(.app(u.path), to: dock.id) } }
                    Button("Add Folder…") { for u in pickFiles(apps: false) { store.addItem(.folder(u.path), to: dock.id) } }
                }
                HStack {
                    TextField("Add a link (github.com)", text: $link).textFieldStyle(.roundedBorder).onSubmit(addLink)
                    Button("Add", action: addLink).disabled(LinkTile.address(link) == nil)
                }
            }
            .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 6) {
                Text("Widgets").font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(WidgetRegistry.categories, id: \.self) { cat in
                            let defs = WidgetRegistry.all.filter { $0.category == cat }
                            if !defs.isEmpty {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(cat).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                                    ForEach(defs) { def in
                                        let has = dock.items.contains { $0.kind == .widget && $0.value == def.id }
                                        HStack(spacing: 8) {
                                            Image(systemName: def.symbol).frame(width: 18).foregroundStyle(.secondary)
                                            Text(def.name).font(.system(size: 12)).lineLimit(1)
                                            Spacer(minLength: 0)
                                            Button { has ? set { $0.items.removeAll { $0.kind == .widget && $0.value == def.id } } : store.addItem(.widget(def.id), to: dock.id) } label: {
                                                Image(systemName: has ? "checkmark.circle.fill" : "plus.circle").foregroundStyle(has ? Color.green : Color.accentColor)
                                            }
                                            .buttonStyle(.plain).help(has ? "Remove from this dock" : "Add to this dock")
                                        }
                                        .padding(.vertical, 3)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .frame(width: 270)
        }
    }

    private func addLink() {
        guard let address = LinkTile.address(link) else { return }
        store.addItem(DockItem(kind: .link, value: address, title: LinkTile.host(address)), to: dock.id)
        link = ""
    }

    private func itemRow(_ item: DockItem) -> some View {
        let def = item.kind == .widget ? WidgetRegistry.byID[item.value] : nil
        return HStack(spacing: 8) {
            Group {
                switch item.kind {
                case .widget: Image(systemName: def?.symbol ?? "questionmark.square.dashed").foregroundStyle(.secondary)
                case .link: Image(systemName: "link").foregroundStyle(.secondary)
                default: Image(nsImage: NSWorkspace.shared.icon(forFile: item.value)).resizable()
                }
            }
            .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.kind == .widget ? (def?.name ?? item.value) : item.kind == .link ? (item.title.isEmpty ? item.value : item.title) : appName(item.value)).font(.system(size: 12.5)).lineLimit(1)
                Text(item.kind == .widget ? "Widget" : item.kind == .app ? "Application" : item.kind == .folder ? "Folder" : "Link").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button { store.moveItem(item.id, in: dock.id, by: -1) } label: { Image(systemName: "chevron.up") }.disabled(dock.items.first == item).help("Move earlier")
            Button { store.moveItem(item.id, in: dock.id, by: 1) } label: { Image(systemName: "chevron.down") }.disabled(dock.items.last == item).help("Move later")
            Button { store.removeItem(item.id, from: dock.id) } label: { Image(systemName: "minus.circle") }.help("Remove")
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 4).padding(.horizontal, 8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
    }

    // ── Style ──────────────────────────────────────────────────────────────
    private var style: some View {
        Form {
            Section("Theme") {
                HStack(spacing: 6) {
                    ForEach(DockStyle.themes, id: \.name) { theme in
                        Button(theme.name) { set { d in
                            // A theme sets the material and colour; your sizes stay.
                            d.style.backdrop = theme.style.backdrop
                            d.style.tint = theme.style.tint
                            d.style.tintStrength = theme.style.tintStrength
                        } }
                    }
                }
            }
            Section("Material") {
                Picker("Background", selection: bind(\.style.backdrop)) { ForEach(Backdrop.allCases, id: \.self) { Text($0.label).tag($0) } }
                Toggle("Tint", isOn: Binding(get: { !dock.style.tint.isEmpty }, set: { on in set { $0.style.tint = on ? "#5B8DEF" : "" } }))
                if !dock.style.tint.isEmpty {
                    ColorPicker("Colour", selection: Binding(get: { dock.style.tintColor ?? .blue }, set: { c in set { $0.style.tint = c.hex } }), supportsOpacity: false)
                    slider("Strength", bind(\.style.tintStrength), 0.05...1, step: 0.05) { "\(Int(($0 * 100).rounded()))%" }
                }
            }
            Section("Size") {
                presets("Icon size", bind(\.style.tile), [("Small", 44), ("Medium", 58), ("Large", 70), ("Huge", 84)])
                slider("", bind(\.style.tile), 36...96, step: 2) { "\(Int($0)) pt" }
                presets("Spacing", bind(\.style.gap), [("Tight", 2), ("Default", 6), ("Roomy", 10), ("Spacious", 16)])
                slider("", bind(\.style.gap), 0...24, step: 1) { "\(Int($0)) pt" }
                presets("Thickness", bind(\.style.pad), [("Thin", 4), ("Standard", 8), ("Thick", 14)])
                slider("", bind(\.style.pad), 2...24, step: 1) { "\(Int(dock.style.tile + $0 * 2)) pt" }
                slider("Corner", bind(\.style.radius), 0...48, step: 1) { "\(Int($0)) pt" }
            }
        }
        .formStyle(.grouped)
    }

    // ── Position ───────────────────────────────────────────────────────────
    private var position: some View {
        Form {
            Section {
                Picker("This dock is", selection: bind(\.floating)) {
                    Text("Pinned to a screen edge").tag(false)
                    Text("Floating").tag(true)
                }
                .pickerStyle(.radioGroup)
            }
            if dock.floating {
                Section("Floating") {
                    Picker("Direction", selection: bind(\.vertical)) {
                        Text("Horizontal").tag(false)
                        Text("Vertical").tag(true)
                    }
                    .pickerStyle(.segmented)
                    Text("Drag the dock by the dotted grip at its start to put it anywhere. It remembers where you left it.").font(.caption).foregroundStyle(.secondary)
                    Button("Put It Back at the Top") { set { $0.x = nil; $0.y = nil } }
                }
            } else {
                Section("Pinned") {
                    Picker("Edge", selection: bind(\.edge)) { ForEach(Edge.allCases, id: \.self) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
                    Picker("Along the edge", selection: bind(\.align)) { ForEach(Align.allCases, id: \.self) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
                }
            }
        }
        .formStyle(.grouped)
    }

    // ── Behaviour ──────────────────────────────────────────────────────────
    private var behaviour: some View {
        Form {
            Section("When the pointer is elsewhere") {
                Picker("This dock should", selection: bind(\.rest)) {
                    ForEach(Rest.allCases.filter { !(dock.floating && $0 == .hide) }, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Stay above windows", isOn: bind(\.aboveWindows)).disabled(dock.rest != .shown)
                if dock.floating { Text("A floating dock can stay visible or shrink to a button; hiding off the screen needs an edge.").font(.caption).foregroundStyle(.secondary) }
            }
            Section("Apps") {
                Toggle("Also show open apps that are not on this dock", isOn: bind(\.showRunning))
            }
            Section {
                Toggle("Show this dock", isOn: bind(\.visible))
            }
        }
        .formStyle(.grouped)
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double, _ format: @escaping (Double) -> String) -> some View {
        HStack {
            if !title.isEmpty { Text(title) }
            Slider(value: value, in: range, step: step)
            Text(format(value.wrappedValue)).monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
        }
    }

    private func presets(_ title: String, _ value: Binding<Double>, _ options: [(String, Double)]) -> some View {
        HStack {
            Text(title)
            Spacer()
            ForEach(options, id: \.0) { name, v in
                Button(name) { value.wrappedValue = v }.buttonStyle(.bordered).tint(value.wrappedValue == v ? .accentColor : nil)
            }
        }
    }
}

/// Ledge's own settings (not one dock's).
struct GeneralSettings: View {
    @EnvironmentObject var store: Store
    @ViewState private var city = Store.shared.config.city

    var body: some View {
        Form {
            Section("The Mac's Dock") {
                Toggle("Replace the Mac's Dock", isOn: Binding(get: { store.config.replaceDock }, set: { store.setReplaceDock($0) }))
                Text("The Mac's own Dock is kept hidden while Ledge runs, and comes back when you turn this off or quit Ledge.").font(.caption).foregroundStyle(.secondary)
                Toggle("Open Ledge at login", isOn: Binding(get: { store.launchAtLogin }, set: { store.launchAtLogin = $0 }))
            }
            Section("Launcher") {
                Toggle("Command-Space opens the Claude bar", isOn: Binding(get: { store.config.commandSpace }, set: { store.setCommandSpace($0) }))
                Text("That shortcut is Spotlight's, so Spotlight's is switched off while this is on, and comes back when you turn it off or quit Ledge. Shift-Command-Space asks about what is in front of you (the selected text, or the document or page). In the bar, Command-1 to Command-4 are Apps, Files, Actions and Clipboard. Option-Space opens the full-screen grid of apps.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Research folders") {
                ForEach(store.config.researchFolders, id: \.self) { f in
                    HStack {
                        Image(systemName: "folder").foregroundStyle(.secondary)
                        Text((f as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button { store.config.researchFolders.removeAll { $0 == f } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                    }
                }
                Button("Add Folder…") { for u in pickFiles(apps: false) where !store.config.researchFolders.contains(u.path) { store.config.researchFolders.append(u.path) } }
                Text("In the launcher, type \u{201C}research\u{201D} and what you want looked into. Claude works in one of these folders in the background (it can read the folder and search the web, not change files) and saves the answer in Documents, Ledge Research.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Zen") {
                Toggle("Zen is on", isOn: Binding(get: { Zen.shared.on }, set: { on in if on != Zen.shared.on { Zen.shared.toggle() } }))
                Toggle("Ask Claude which sites and apps a task needs", isOn: $store.config.zenAsk)
                Toggle("Dim everything but the window I am working in", isOn: Binding(get: { store.config.zenDim }, set: { store.config.zenDim = $0; Zen.shared.dimChanged() }))
                TextField("Apps closed in Zen", text: Binding(get: { store.config.zenApps.joined(separator: ", ") }, set: { store.config.zenApps = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }), axis: .vertical)
                Text("Zen quiets Ledge, Lumen and NotchPad together. Apps whose name has one of these words are closed while it is on. Lumen has its own list of sites.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Day plan") {
                Toggle("Ask for today's plan each morning", isOn: Binding(get: { store.config.morningPlan }, set: { store.config.morningPlan = $0 }))
                Button("Open today's plan") { PlanWindow.shared.show() }
                Text("The first time you use the Mac after 5 AM, Ledge asks what the plan is, reads today's calendar and what your inbox is waiting on, and lays the day out. Nothing goes on the calendar until you press the button, and email is only ever drafted.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Badges and minimised windows") {
                Toggle("Show notification badges on apps", isOn: Binding(get: { store.config.badges }, set: { on in
                    store.config.badges = on
                    if on && !Badges.shared.trusted { Badges.shared.askPermission() }
                    Badges.shared.set(on: on)
                }))
                Text("Badges and the Minimised button read other apps through Accessibility (System Settings, Privacy & Security, Accessibility).").font(.caption).foregroundStyle(.secondary)
            }
            Section("Weather") {
                HStack {
                    TextField("City", text: $city).onSubmit { Weather.shared.setCity(city) }
                    Button("Set") { Weather.shared.setCity(city) }
                }
                Text("The city name is sent to Open-Meteo to get its weather. Nothing else leaves your Mac.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Favourite apps") {
                ForEach(store.config.favourites, id: \.self) { path in
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 22, height: 22)
                        Text(appName(path)).lineLimit(1)
                        Spacer()
                        Button { store.moveFavourite(path, by: -1) } label: { Image(systemName: "chevron.up") }.disabled(store.config.favourites.first == path)
                        Button { store.moveFavourite(path, by: 1) } label: { Image(systemName: "chevron.down") }.disabled(store.config.favourites.last == path)
                        Button { store.setFavourite(path, false) } label: { Image(systemName: "minus.circle") }
                    }
                    .buttonStyle(.borderless)
                }
                Button("Add App…") { for u in pickFiles(apps: true) { store.setFavourite(u.path, true) } }
            }
            Section {
                Button("Quit Ledge") { NSApp.terminate(nil) }
            }
        }
        .formStyle(.grouped)
    }
}

/// Every widget in the catalogue drawn at dock size, wide and compact, in one window: for looking them over while
/// building (LEDGE_GALLERY=1), and a quick way to see what there is.
final class WidgetGallery {
    static let shared = WidgetGallery()
    private var window: NSWindow?

    /// Save the whole gallery as a PNG (LEDGE_GALLERY_SHOT=<file>), without needing it on screen.
    func save(to path: String, only: Set<String>? = nil, tile: CGFloat? = nil, done: (() -> Void)? = nil) {
        let host = NSHostingView(rootView: GalleryView(flat: true, only: only, tileSize: tile).environmentObject(Store.shared).frame(width: 1180))
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        w.contentView = host
        let size = host.fittingSize
        w.setContentSize(size)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        // Give the widgets a moment to read their first values before the picture is taken.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            done?()
        }
    }

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 860), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            w.title = "Ledge Widgets"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: GalleryView().environmentObject(Store.shared))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct GalleryView: View {
    private let tile: CGFloat = 58
    /// For saving it as a picture: draw it all, without the scroll view.
    var flat = false
    /// Draw only these widgets (for a close look at a few); nil draws them all.
    var only: Set<String>? = nil
    /// Tile size: bigger for a close look.
    var tileSize: CGFloat? = nil

    var body: some View {
        if flat { content.background(Color(nsColor: .underPageBackgroundColor)).environment(\.dockEdge, .top) } else { scrolling }
    }

    private var scrolling: some View {
        ScrollView { content }
            .background(Color(nsColor: .underPageBackgroundColor))
            .environment(\.dockEdge, .top)
    }

    private var content: some View {
        Group {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(WidgetRegistry.categories, id: \.self) { cat in
                    let defs = WidgetRegistry.all.filter { $0.category == cat && (only?.contains($0.id) ?? true) }
                    if !defs.isEmpty {
                        Text(cat).font(.headline)
                        FlowRows(defs: defs, tile: tileSize ?? tile)
                    }
                }
            }
            .padding(20)
        }
    }
}

/// Widgets laid out in rows that wrap, each with its name, its wide form and its compact form.
struct FlowRows: View {
    let defs: [WidgetDef]
    let tile: CGFloat

    var body: some View {
        let rows = FlowRows.rows(widths: defs.map { tile * $0.span + tile + 26 }, limit: 1120)
        VStack(alignment: .leading, spacing: 12) {
            ForEach(rows, id: \.self) { row in
                HStack(alignment: .top, spacing: 14) {
                    ForEach(row, id: \.self) { i in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                defs[i].make(false).frame(width: tile * defs[i].span, height: tile)
                                defs[i].make(true).frame(width: tile, height: tile)
                            }
                            .padding(6).background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            Text(defs[i].name).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
        }
    }

    /// Pack item indexes into rows no wider than `limit`.
    static func rows(widths: [CGFloat], limit: CGFloat) -> [[Int]] {
        var out: [[Int]] = [[]], used: CGFloat = 0
        for (i, w) in widths.enumerated() {
            if !out[out.count - 1].isEmpty, used + w > limit {
                out.append([])
                used = 0
            }
            out[out.count - 1].append(i)
            used += w + 14
        }
        return out
    }
}
