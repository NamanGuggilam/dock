import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Without full Xcode, @State is a macro the toolchain cannot expand: this alias is the property wrapper itself.
typealias ViewState = State

/// The strip. At the start, two buttons hold your apps so the strip stays short: Apps (favourites and most used)
/// and Open (what is running). Then the live tiles, then (only if you ask for them in Settings) app icons, then your
/// folders, the Trash and the Settings button. Files dropped on it are pinned (apps, folders) or put on the shelf.
struct StripView: View {
    @EnvironmentObject var store: Store
    @ObservedObject var running = RunningApps.shared
    @ObservedObject var metrics = StripMetrics.shared
    @ObservedObject var zen = Zen.shared

    var body: some View {
        let c = store.config
        let tile = CGFloat(c.tile)
        let vertical = c.edge.vertical
        let layout = vertical ? AnyLayout(VStackLayout(spacing: c.gap)) : AnyLayout(HStackLayout(spacing: c.gap))
        let favourites = c.appsOnStrip == .none ? [] : store.pinnedApps
        let extras = c.appsOnStrip == .all ? RunningApps.extras(running: running.paths, pinned: store.pinnedApps.map(\.path)) : []
        Group {
            if metrics.collapsed {
                // Shrunk to one button: the pointer on it brings the whole strip back.
                Image(systemName: "square.grid.2x2").font(.system(size: tile * 0.32, weight: .medium)).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(vertical ? .vertical : .horizontal, showsIndicators: false) {
                    layout {
                        ForEach(store.widgets, id: \.self) { w in
                            widget(w).frame(width: tile, height: tile)
                        }
                        if !favourites.isEmpty || !extras.isEmpty {
                            Separator(vertical: vertical, tile: tile)
                            ForEach(favourites) { p in AppTile(path: p.path, pinned: p).frame(width: tile, height: tile) }
                            ForEach(extras, id: \.self) { path in AppTile(path: path, pinned: nil).frame(width: tile, height: tile) }
                        }
                        if !store.pinnedFolders.isEmpty || store.showsTrash || store.showsSettings { Separator(vertical: vertical, tile: tile) }
                        ForEach(store.pinnedFolders) { p in
                            FolderTile(item: p).frame(width: tile, height: tile)
                        }
                        if store.showsTrash { TrashTile().frame(width: tile, height: tile) }
                        if store.showsSettings { SettingsTile().frame(width: tile, height: tile) }
                    }
                    .padding(StripController.pad)
                    .background(GeometryReader { g in Color.clear.onAppear { StripMetrics.shared.content = g.size }.onChange(of: g.size) { _, size in StripMetrics.shared.content = size } })
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(GlassBackground(config: c))
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            loadURLs(providers) { store.add(urls: $0) }
            return true
        }
        .contextMenu { StripMenu() }
    }

    @ViewBuilder private func widget(_ w: Widget) -> some View {
        switch w {
        case .apps: AppsTile()
        case .zen: ZenTile()
        case .calculator: CalculatorTile()
        case .minimized: MinimizedTile()
        case .open: OpenTile()
        case .clock: ClockTile()
        case .weather: WeatherTile()
        case .pomodoro: PomodoroTile()
        case .system: SystemTile()
        case .clipboard: ClipboardTile()
        case .awake: AwakeTile()
        case .shelf: ShelfTile()
        case .trash: TrashTile()
        case .settings: SettingsTile()
        }
    }
}

/// The strip's material. Liquid Glass (regular or clear, optionally tinted) where the system has it (macOS 26 and
/// later); a frosted material or a solid colour otherwise or by choice.
struct GlassBackground: ViewModifier {
    let config: Config

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: min(config.radius, (config.tile + StripController.pad * 2) / 2), style: .continuous)
        let tint = config.tintColor?.opacity(config.tintStrength)
        switch config.backdrop {
        case .solid:
            content.background((config.tintColor ?? Color(nsColor: .windowBackgroundColor)).opacity(max(0.15, config.tintStrength)), in: shape).overlay(shape.strokeBorder(.white.opacity(0.14)))
        case .frosted:
            content.background(.ultraThinMaterial, in: shape).background(tint ?? .clear, in: shape).overlay(shape.strokeBorder(.white.opacity(0.14)))
        case .glass, .clearGlass:
            if #available(macOS 26.0, *) {
                let glass: Glass = config.backdrop == .clearGlass ? .clear : .regular
                content.glassEffect(tint.map { glass.tint($0) } ?? glass, in: shape)
            } else {
                content.background(.ultraThinMaterial, in: shape).background(tint ?? .clear, in: shape).overlay(shape.strokeBorder(.white.opacity(0.14)))
            }
        }
    }
}

/// The thin line between the strip's sections.
struct Separator: View {
    let vertical: Bool
    let tile: CGFloat
    var body: some View {
        Capsule().fill(Color.primary.opacity(0.18)).frame(width: vertical ? tile * 0.6 : 1, height: vertical ? 1 : tile * 0.6)
    }
}

func loadURLs(_ providers: [NSItemProvider], _ done: @escaping ([URL]) -> Void) {
    var urls: [URL] = []
    let group = DispatchGroup()
    for p in providers where p.canLoadObject(ofClass: URL.self) {
        group.enter()
        _ = p.loadObject(ofClass: URL.self) { url, _ in
            if let url, url.isFileURL { DispatchQueue.main.async { urls.append(url) } }
            DispatchQueue.main.async { group.leave() }
        }
    }
    group.notify(queue: .main) { done(urls) }
}

/// Right-click anywhere on the strip.
struct StripMenu: View {
    var body: some View {
        Button("Ledge Settings…") { SettingsWindow.shared.show() }
        Button("Quit Ledge") { NSApp.terminate(nil) }
    }
}

/// Choose apps or folders to add.
func pickToAdd(apps: Bool, into store: Store) {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = !apps
    panel.canChooseFiles = apps
    if apps {
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
    }
    NSApp.activate(ignoringOtherApps: true)
    if panel.runModal() == .OK { store.add(urls: panel.urls) }
}

/// Clicking a tile whose popover is open closes it. A popover also closes by itself on any click outside it, the
/// tile included, so the click that just closed a tile's popover must not open that same tile again. Any OTHER
/// tile opens at once: the guard is per tile. (It used to be shared, so going from one open tile to another took
/// two clicks.)
enum PopGuard {
    static var closedAt = Date.distantPast
    static var closedBy: UUID?
    static func canOpen(_ id: UUID) -> Bool { closedBy != id || Date().timeIntervalSince(closedAt) > 0.25 }
    static func closed(_ id: UUID) {
        closedBy = id
        closedAt = Date()
    }
}

/// Only one tile's popover is open at a time, and the tiles say so themselves: opening one closes the others in
/// the same step, instead of leaving it to the system to dismiss the old one while the new one is appearing (which
/// could leave a tile thinking it was closed while its popover was still up, so the next click did nothing).
enum PopCenter {
    static var closers: [UUID: () -> Void] = [:]
    static func closeOthers(than id: UUID) {
        for (other, close) in closers where other != id { close() }
    }
}

struct PopTap: ViewModifier {
    @Binding var open: Bool
    var before: () -> Void
    @ViewState private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onTapGesture {
                if open {
                    open = false
                } else if PopGuard.canOpen(id) {
                    PopCenter.closeOthers(than: id)
                    before()
                    open = true
                }
            }
            .onChange(of: open) { _, now in if !now { PopGuard.closed(id) } }
            .onAppear { PopCenter.closers[id] = { if open { open = false } } }
            .onDisappear { PopCenter.closers[id] = nil }
    }
}

extension View {
    /// Tap to open or close a tile's popover. `before` runs just before it opens.
    func popTap(_ open: Binding<Bool>, before: @escaping () -> Void = {}) -> some View {
        modifier(PopTap(open: open, before: before))
    }
}

/// The look every tile shares: a soft rounded square that lifts a little under the pointer.
struct TileBox<Content: View>: View {
    var active = false
    @ViewBuilder var content: Content
    @ViewState private var hover = false

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(active ? Color.accentColor.opacity(0.28) : Color.primary.opacity(hover ? 0.12 : 0.05)))
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.12), value: hover)
    }
}

// ── Clock ──────────────────────────────────────────────────────────────────
struct ClockTile: View {
    @ObservedObject var clock = Clock.shared
    var body: some View {
        TileBox {
            VStack(spacing: 1) {
                // Just the digits: the AM / PM mark (and the space before it, which is not always a plain space) is left out.
                Text(clock.now.formatted(.dateTime.hour().minute()).replacingOccurrences(of: "\\s*[AaPp]\\.?[Mm]\\.?", with: "", options: .regularExpression))
                    .font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                Text(clock.now.formatted(.dateTime.weekday(.abbreviated).day()))
                    .font(.system(size: 9.5, weight: .medium)).foregroundStyle(.secondary)
            }
            .minimumScaleFactor(0.7).lineLimit(1).padding(.horizontal, 3)
        }
        .help(clock.now.formatted(date: .complete, time: .shortened))
    }
}

// ── Weather ────────────────────────────────────────────────────────────────
struct WeatherTile: View {
    @EnvironmentObject var store: Store
    @ObservedObject var weather = Weather.shared
    @ViewState private var open = false
    @ViewState private var city = ""

    var body: some View {
        let look = Weather.look(weather.code)
        TileBox {
            VStack(spacing: 2) {
                Image(systemName: weather.temperature == nil ? "location.slash" : look.symbol).font(.system(size: 16)).symbolRenderingMode(.hierarchical)
                Text(weather.temperature.map { "\(Int($0.rounded()))°" } ?? "Set city").font(.system(size: weather.temperature == nil ? 9 : 12, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .popTap($open) { city = weather.place }
        .help(weather.temperature == nil ? "Weather: click to set your city" : "\(look.word) in \(weather.place)")
        .popover(isPresented: $open, arrowEdge: store.config.edge.popoverEdge) {
            VStack(alignment: .leading, spacing: 10) {
                if let t = weather.temperature {
                    HStack(spacing: 10) {
                        Image(systemName: look.symbol).font(.system(size: 28)).symbolRenderingMode(.hierarchical)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Int(t.rounded()))\(weather.unit) · \(look.word)").font(.headline)
                            if let h = weather.high, let l = weather.low { Text("High \(Int(h.rounded()))°, low \(Int(l.rounded()))°").font(.subheadline).foregroundStyle(.secondary) }
                        }
                    }
                }
                Text("City").font(.caption).foregroundStyle(.secondary)
                HStack {
                    TextField("Chicago", text: $city).textFieldStyle(.roundedBorder).frame(width: 170).onSubmit { weather.setCity(city) }
                    Button("Set") { weather.setCity(city) }
                }
                if let e = weather.error { Text(e).font(.caption).foregroundStyle(.red) }
                Text("The city name is sent to Open-Meteo to get its weather. Nothing else leaves your Mac.").font(.caption2).foregroundStyle(.tertiary).frame(width: 230, alignment: .leading)
            }
            .padding(14)
        }
    }
}

// ── Focus timer ────────────────────────────────────────────────────────────
struct PomodoroTile: View {
    @ObservedObject var timer = Pomodoro.shared
    var body: some View {
        TileBox(active: timer.running && timer.phase == .focus) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.12), lineWidth: 3)
                Circle().trim(from: 0, to: timer.progress).stroke(timer.phase == .focus ? Color.accentColor : Color.green, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                Text(timer.running || timer.progress > 0 ? String(format: "%d:%02d", timer.remaining / 60, timer.remaining % 60) : "\(timer.total / 60)m")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded)).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1).padding(.horizontal, 6)
            }
            .padding(7)
        }
        .onTapGesture { timer.toggle() }
        .help(timer.running ? "\(timer.phase == .focus ? "Focus" : "Break"): click to pause" : "Focus timer: click to start")
        .contextMenu {
            Button(timer.running ? "Pause" : "Start") { timer.toggle() }
            Button("Skip to \(timer.phase == .focus ? "Break" : "Focus")") { timer.skip() }
            Button("Reset") { timer.reset() }
            Divider()
            ForEach([15, 25, 50], id: \.self) { m in Button("Focus for \(m) Minutes") { timer.setFocus(minutes: m) } }
            Divider()
            StripMenu()
        }
    }
}

// ── System ─────────────────────────────────────────────────────────────────
struct SystemTile: View {
    @EnvironmentObject var store: Store
    @ObservedObject var stats = SystemStats.shared
    @ViewState private var open = false

    var body: some View {
        TileBox {
            VStack(alignment: .leading, spacing: 4) {
                bar("cpu", stats.cpu)
                bar("memorychip", stats.memory)
                if let b = stats.battery { bar(stats.charging ? "bolt.fill" : "battery.75", b, good: true) }
            }
            .padding(.horizontal, 8)
        }
        .popTap($open)
        .help("Processor \(pct(stats.cpu)), memory \(pct(stats.memory))" + (stats.battery.map { ", battery \(pct($0))" } ?? ""))
        .popover(isPresented: $open, arrowEdge: store.config.edge.popoverEdge) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow { Text("Processor").foregroundStyle(.secondary); Text(pct(stats.cpu)).monospacedDigit() }
                GridRow { Text("Memory").foregroundStyle(.secondary); Text(pct(stats.memory)).monospacedDigit() }
                if let b = stats.battery { GridRow { Text("Battery").foregroundStyle(.secondary); Text(pct(b) + (stats.charging ? ", charging" : "")).monospacedDigit() } }
                Divider()
                Button("Open Activity Monitor") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")) }
            }
            .padding(14)
        }
    }

    private func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

    /// One row: a small symbol and a level bar. `good`: full is good (battery); otherwise full is busy.
    private func bar(_ symbol: String, _ value: Double, good: Bool = false) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 7.5)).frame(width: 10).foregroundStyle(.secondary)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.12))
                    Capsule().fill(color(value, good: good)).frame(width: max(3, g.size.width * min(1, max(0, value))))
                }
            }
            .frame(height: 4)
        }
    }

    private func color(_ v: Double, good: Bool) -> Color {
        if good { return v < 0.2 ? .red : v < 0.4 ? .orange : .green }
        return v > 0.9 ? .red : v > 0.7 ? .orange : .accentColor
    }
}

// ── Clipboard ──────────────────────────────────────────────────────────────
struct ClipboardTile: View {
    @EnvironmentObject var store: Store
    @ObservedObject var clips = ClipboardHistory.shared
    @ViewState private var open = false

    var body: some View {
        TileBox {
            VStack(spacing: 2) {
                Image(systemName: "doc.on.clipboard").font(.system(size: 16))
                Text("\(clips.items.count)").font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            }
        }
        .popTap($open)
        .help("Clipboard: the last \(ClipboardHistory.limit) things you copied")
        .popover(isPresented: $open, arrowEdge: store.config.edge.popoverEdge) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Clipboard").font(.headline)
                    Spacer()
                    Button("Clear") { clips.clear() }.disabled(clips.items.isEmpty)
                }
                if clips.items.isEmpty {
                    Text("Text you copy shows up here. It is kept in memory only and is gone when Ledge quits.").font(.caption).foregroundStyle(.secondary)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(clips.items, id: \.self) { s in
                            Button {
                                clips.copy(s)
                                open = false
                            } label: {
                                Text(s.trimmingCharacters(in: .whitespacesAndNewlines)).lineLimit(2).font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 5).padding(.horizontal, 8).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(.plain).help("Click to copy it again")
                        }
                    }
                }
                .frame(maxHeight: 320)
            }
            .padding(12).frame(width: 300)
        }
    }
}

// ── Keep awake ─────────────────────────────────────────────────────────────
struct AwakeTile: View {
    @ObservedObject var awake = KeepAwake.shared
    var body: some View {
        TileBox(active: awake.on) {
            Image(systemName: awake.on ? "cup.and.saucer.fill" : "cup.and.saucer").font(.system(size: 18))
        }
        .onTapGesture { awake.toggle() }
        .help(awake.on ? "Keeping the Mac awake: click to stop" : "Keep the Mac awake")
    }
}

// ── File shelf ─────────────────────────────────────────────────────────────
struct ShelfTile: View {
    @EnvironmentObject var store: Store
    @ViewState private var open = false
    @ViewState private var targeted = false

    var body: some View {
        TileBox(active: targeted) {
            VStack(spacing: 2) {
                Image(systemName: store.config.shelf.isEmpty ? "tray" : "tray.full").font(.system(size: 17))
                Text("\(store.config.shelf.count)").font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            }
        }
        .popTap($open)
        .help("Shelf: drop files here to hold them; drag them out when you need them")
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            loadURLs(providers) { store.addToShelf($0) }
            return true
        }
        .popover(isPresented: $open, arrowEdge: store.config.edge.popoverEdge) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Shelf").font(.headline)
                    Spacer()
                    Button("Clear") { store.config.shelf = [] }.disabled(store.config.shelf.isEmpty)
                }
                if store.config.shelf.isEmpty { Text("Drop files on the shelf tile to hold them here. The files stay where they are; the shelf only remembers them.").font(.caption).foregroundStyle(.secondary) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(store.config.shelf, id: \.self) { path in
                            FileRow(path: path) { store.config.shelf.removeAll { $0 == path } }
                        }
                    }
                }
                .frame(maxHeight: 320)
            }
            .padding(12).frame(width: 300)
        }
    }
}

/// A file in a list: icon and name. Click opens it, drag takes it somewhere, the x takes it off the list.
struct FileRow: View {
    let path: String
    var remove: (() -> Void)?
    @ViewState private var hover = false

    var body: some View {
        let url = URL(fileURLWithPath: path)
        let missing = !FileManager.default.fileExists(atPath: path)
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 20, height: 20)
            Text(FileManager.default.displayName(atPath: path)).lineLimit(1).truncationMode(.middle).font(.system(size: 12)).foregroundStyle(missing ? .secondary : .primary)
            Spacer(minLength: 0)
            if let remove, hover { Button(action: remove) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }.buttonStyle(.plain).help("Take it off the shelf") }
        }
        .padding(.vertical, 4).padding(.horizontal, 6)
        .background(Color.primary.opacity(hover ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { if !missing { NSWorkspace.shared.open(url) } }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        .help(missing ? "This file has been moved or deleted" : path)
    }
}

// ── The two app buttons ────────────────────────────────────────────────────
/// Bring an app forward (un-hiding it), or launch it.
func openApp(_ path: String) {
    if let app = RunningApps.instance(at: path) {
        if app.isHidden { app.unhide() }
        app.activate(options: [.activateAllWindows])
    }
    // Opening a running app also brings back a window when it has none (what a Dock click does).
    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration())
}

func appName(_ path: String) -> String {
    FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
}

/// An app's badge (the count it puts on its Dock icon).
struct BadgeMark: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 9.5, weight: .bold, design: .rounded)).foregroundStyle(.white).lineLimit(1)
            .padding(.horizontal, 4.5).frame(minWidth: 16, minHeight: 16).background(Color.red, in: Capsule())
    }
}

/// An icon that pulses while its app is launching (what the Dock shows by bouncing it).
struct Launching: ViewModifier {
    let on: Bool
    @ViewState private var up = false
    func body(content: Content) -> some View {
        content.offset(y: on && up ? -5 : 0)
            .animation(on ? .easeInOut(duration: 0.32).repeatForever(autoreverses: true) : .easeOut(duration: 0.15), value: up)
            .onChange(of: on, initial: true) { _, now in up = now }
    }
}

/// A grid of apps in a popover: icon and name. Click opens; right-click for more.
struct AppGrid: View {
    let title: String
    let paths: [String]
    var empty = ""
    var done: () -> Void
    @EnvironmentObject var store: Store
    @ObservedObject var running = RunningApps.shared
    @ObservedObject var badges = Badges.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption).foregroundStyle(.secondary).textCase(.uppercase)
            if paths.isEmpty { Text(empty).font(.caption).foregroundStyle(.tertiary) }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(76), spacing: 6), count: 5), spacing: 10) {
                ForEach(paths, id: \.self) { path in
                    let isRunning = running.paths.contains(path)
                    let pinned = store.pinnedApps.first { $0.path == path }
                    Button {
                        openApp(path)
                        done()
                    } label: {
                        VStack(spacing: 3) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 46, height: 46)
                                .overlay(alignment: .topTrailing) { if let b = badges.labels[path] { BadgeMark(text: b).offset(x: 6, y: -4) } }
                                .modifier(Launching(on: running.launching.contains(path)))
                            Text(appName(path)).font(.system(size: 10.5)).lineLimit(1).truncationMode(.tail).frame(width: 74)
                            Circle().fill(Color.primary.opacity(isRunning ? 0.7 : 0)).frame(width: 4, height: 4)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if isRunning {
                            Button("Hide") { RunningApps.instance(at: path)?.hide() }
                            Button("Quit") { RunningApps.instance(at: path)?.terminate() }
                        }
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                        Divider()
                        if let pinned { Button("Remove from Favourites") { store.unpin(pinned) } } else { Button("Add to Favourites") { store.pin(path: path) } }
                    }
                }
            }
        }
    }
}

/// Apps: your favourites, then the apps you use most.
struct AppsTile: View {
    @EnvironmentObject var store: Store
    @ObservedObject var usage = Usage.shared
    @ViewState private var open = false

    var body: some View {
        TileBox(active: open) {
            Image(systemName: "square.grid.2x2.fill").font(.system(size: 19))
        }
        .popTap($open)
        .help("Apps: your favourites and the ones you use most")
        .popover(isPresented: $open, arrowEdge: store.config.edge.popoverEdge) {
            let favourites = store.pinnedApps.map(\.path)
            VStack(alignment: .leading, spacing: 14) {
                AppGrid(title: "Favourites", paths: favourites, empty: "Drop an app on Ledge, or add one in Settings.") { open = false }
                AppGrid(title: "Most used", paths: Usage.mostUsed(usage.counts, excluding: favourites, limit: 10), empty: "Apps you use often will show up here.") { open = false }
                Button {
                    open = false
                    Launcher.shared.open()
                } label: { Label("All Apps", systemImage: "square.grid.3x3").frame(maxWidth: .infinity) }
                    .controlSize(.large).help("Every app, full screen (Option-Space from anywhere)")
            }
            .padding(14).environmentObject(store)
        }
    }
}

/// Open: every app that is running.
struct OpenTile: View {
    @EnvironmentObject var store: Store
    @ObservedObject var running = RunningApps.shared
    @ObservedObject var badges = Badges.shared
    @ViewState private var open = false

    var body: some View {
        let waiting = badges.labels.filter { running.paths.contains($0.key) }.count
        TileBox(active: open) {
            VStack(spacing: 2) {
                Image(systemName: "macwindow.on.rectangle").font(.system(size: 17))
                Text("\(running.paths.count)").font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            }
            .modifier(Launching(on: !running.launching.isEmpty))
        }
        .overlay(alignment: .topTrailing) { if waiting > 0 { BadgeMark(text: "\(waiting)").offset(x: 3, y: -3) } }
        .popTap($open)
        .help("Open apps")
        .popover(isPresented: $open, arrowEdge: store.config.edge.popoverEdge) {
            AppGrid(title: "Open now", paths: running.paths, empty: "No apps are open.") { open = false }.padding(14).environmentObject(store)
        }
    }
}

/// A small calculator: type or click, = works it out, the answer can be copied.
struct CalculatorTile: View {
    @EnvironmentObject var store: Store
    @ViewState private var open = false
    @ViewState private var text = ""
    @ViewState private var answer = ""
    @FocusState private var typing: Bool

    private let keys = [["7", "8", "9", "/"], ["4", "5", "6", "*"], ["1", "2", "3", "-"], ["0", ".", "=", "+"]]

    var body: some View {
        TileBox(active: open) {
            Image(systemName: "plus.forwardslash.minus").font(.system(size: 19))
        }
        .popTap($open)
        .help("Calculator")
        .popover(isPresented: $open, arrowEdge: store.config.edge.popoverEdge) {
            VStack(spacing: 8) {
                VStack(alignment: .trailing, spacing: 2) {
                    TextField("0", text: $text).textFieldStyle(.plain).font(.system(size: 20, design: .rounded)).multilineTextAlignment(.trailing).focused($typing)
                        .onSubmit { work() }
                        .onChange(of: text) { _, now in answer = Sum.answer(now) ?? "" }
                    Text(answer.isEmpty ? " " : "= \(answer)").font(.system(size: 13, design: .rounded)).foregroundStyle(.secondary).monospacedDigit()
                }
                .padding(10).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                ForEach(keys, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(row, id: \.self) { k in
                            Button { k == "=" ? work() : (text += k) } label: {
                                Text(k == "*" ? "×" : k == "/" ? "÷" : k).font(.system(size: 16, weight: .medium, design: .rounded)).frame(width: 46, height: 36)
                                    .background(("+-*/=".contains(k) ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.08)), in: RoundedRectangle(cornerRadius: 9))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                HStack(spacing: 6) {
                    Button("Clear") { text = "" }
                    Button("( )") { text += text.filter { $0 == "(" }.count > text.filter { $0 == ")" }.count ? ")" : "(" }
                    Button { text = String(text.dropLast()) } label: { Image(systemName: "delete.left") }
                    Spacer()
                    Button("Copy") {
                        let value = answer.isEmpty ? text : answer
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(value, forType: .string)
                    }
                    .disabled(text.isEmpty)
                }
            }
            .padding(12).frame(width: 226)
            .onAppear { typing = true }
        }
    }

    /// = : the answer becomes the line, ready to carry on from.
    private func work() {
        if let a = Sum.answer(text) { text = a }
    }
}

/// Zen: one switch quiets the whole desktop (this strip, Lumen, NotchPad). Off: click to say what you are working
/// on (or nothing) and start. On: click to come back.
struct ZenTile: View {
    @EnvironmentObject var store: Store
    @ObservedObject var zen = Zen.shared
    @ViewState private var open = false
    @ViewState private var task = ""
    @ViewState private var music = true
    @ViewState private var guardID = UUID()
    @FocusState private var typing: Bool

    var body: some View {
        TileBox(active: zen.on) {
            Image(systemName: zen.on ? "leaf.fill" : "leaf").font(.system(size: 19)).foregroundStyle(zen.on ? Color.green : Color.primary)
        }
        .onTapGesture {
            if zen.on {
                zen.stop()
            } else if open {
                open = false
            } else if PopGuard.canOpen(guardID) {
                PopCenter.closeOthers(than: guardID)
                open = true
            }
        }
        .onChange(of: open) { _, now in if !now { PopGuard.closed(guardID) } }
        .onAppear { PopCenter.closers[guardID] = { if open { open = false } } }
        .onDisappear { PopCenter.closers[guardID] = nil }
        .help(zen.on ? (zen.task.isEmpty ? "Zen is on: click to come back" : "Zen: \(zen.task). Click to come back") : "Zen: quiet everything and keep only what you are working on")
        .popover(isPresented: $open, arrowEdge: store.config.edge.popoverEdge) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Zen").font(.headline)
                TextField("What are you working on? (ACT prep, physics paper…)", text: $task).textFieldStyle(.roundedBorder).frame(width: 300).focused($typing).onSubmit { start() }
                Toggle("Start my music", isOn: $music)
                Toggle("Ask Claude which sites and apps it needs", isOn: Binding(get: { store.config.zenAsk }, set: { store.config.zenAsk = $0 })).disabled(ZenAdvisor.tool == nil)
                Text(task.trimmingCharacters(in: .whitespaces).isEmpty
                    ? "With nothing typed, Zen quiets the desktop and rests streaming apps and sites."
                    : "Lumen keeps only the tabs for this, searches and the right sidebar; other apps are hidden until you come back.")
                    .font(.caption).foregroundStyle(.secondary).frame(width: 300, alignment: .leading)
                HStack {
                    Spacer()
                    Button("Start") { start() }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(14)
            .onAppear { typing = true }
        }
    }

    private func start() {
        open = false
        zen.start(task: task, music: music, ask: store.config.zenAsk)
    }
}

/// Minimised windows: the Dock keeps them at its end; here they are behind one button. Click a window to bring it
/// back. (Reading other apps' windows needs Accessibility permission.)
struct MinimizedTile: View {
    @EnvironmentObject var store: Store
    @ObservedObject var windows = MinimizedWindows.shared
    @ViewState private var open = false

    var body: some View {
        TileBox(active: open) {
            VStack(spacing: 2) {
                Image(systemName: "arrow.down.right.and.arrow.up.left.rectangle").font(.system(size: 16))
                Text("\(windows.items.count)").font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            }
        }
        .overlay(alignment: .topTrailing) { if !windows.trusted { BadgeMark(text: "!").offset(x: 3, y: -3) } }
        .popTap($open) {
            // The first click without the permission asks macOS for it straight away.
            if !windows.trusted { Badges.shared.askPermission() }
            windows.refresh()
        }
        .help(windows.trusted ? "Minimised windows" : "Minimised windows: needs Accessibility permission (click)")
        .popover(isPresented: $open, arrowEdge: store.config.edge.popoverEdge) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Minimised").font(.headline)
                if !windows.trusted {
                    Text("To see and bring back minimised windows, Ledge needs Accessibility permission.").font(.caption).foregroundStyle(.secondary)
                    Button("Allow in System Settings…") { Badges.shared.askPermission() }
                } else if windows.items.isEmpty {
                    Text("No windows are minimised.").font(.caption).foregroundStyle(.secondary)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(windows.items) { w in
                            Button {
                                windows.restore(w)
                                open = false
                            } label: {
                                HStack(spacing: 8) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: w.appPath)).resizable().frame(width: 22, height: 22)
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(w.title.isEmpty ? w.appName : w.title).font(.system(size: 12)).lineLimit(1)
                                        if !w.title.isEmpty { Text(w.appName).font(.system(size: 10)).foregroundStyle(.secondary) }
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 4).padding(.horizontal, 6).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 320)
            }
            .padding(12).frame(width: 300)
        }
    }
}

struct SettingsTile: View {
    var body: some View {
        TileBox {
            Image(systemName: "gearshape").font(.system(size: 19))
        }
        .onTapGesture { SettingsWindow.shared.show() }
        .help("Ledge settings")
    }
}

// ── Apps: yours, and whatever else is running ──────────────────────────────
struct AppTile: View {
    let path: String
    /// nil: running but not kept in Ledge.
    let pinned: Pinned?
    @EnvironmentObject var store: Store
    @ObservedObject var running = RunningApps.shared
    @ObservedObject var badges = Badges.shared

    var body: some View {
        let isRunning = running.paths.contains(path)
        let name = FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
        TileBox(active: running.frontmost == path) {
            ZStack(alignment: .bottom) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().aspectRatio(contentMode: .fit).padding(5)
                    .overlay(alignment: .topTrailing) { if let b = badges.labels[path] { BadgeMark(text: b) } }
                    .modifier(Launching(on: running.launching.contains(path)))
                if isRunning { Circle().fill(Color.primary.opacity(0.75)).frame(width: 4, height: 4).padding(.bottom, 1.5) }
            }
        }
        .onTapGesture { open() }
        .help(name)
        .contextMenu {
            Button(isRunning ? "Show" : "Open") { open() }
            if isRunning {
                Button("Hide") { RunningApps.instance(at: path)?.hide() }
                Button("Quit") { RunningApps.instance(at: path)?.terminate() }
            }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
            Divider()
            if let pinned {
                Button("Move Earlier") { store.move(pinned, by: -1) }.disabled(store.pinnedApps.first == pinned)
                Button("Move Later") { store.move(pinned, by: 1) }.disabled(store.pinnedApps.last == pinned)
                Button("Remove from Ledge") { store.unpin(pinned) }
            } else {
                Button("Keep in Ledge") { store.pin(path: path) }
            }
            Divider()
            StripMenu()
        }
    }

    private func open() { openApp(path) }
}

// ── Folders ────────────────────────────────────────────────────────────────
struct FolderTile: View {
    let item: Pinned
    @EnvironmentObject var store: Store
    @ViewState private var open = false

    var body: some View {
        TileBox {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.path)).resizable().aspectRatio(contentMode: .fit).padding(5)
        }
        .popTap($open)
        .help(item.name)
        .contextMenu {
            Button("Open in Finder") { NSWorkspace.shared.open(item.url) }
            Divider()
            Button("Move Earlier") { store.move(item, by: -1) }.disabled(store.pinnedFolders.first == item)
            Button("Move Later") { store.move(item, by: 1) }.disabled(store.pinnedFolders.last == item)
            Button("Remove from Ledge") { store.unpin(item) }
            Divider()
            StripMenu()
        }
        .popover(isPresented: $open, arrowEdge: store.config.edge.popoverEdge) { FolderList(folder: item.url) }
    }
}

// ── Trash ──────────────────────────────────────────────────────────────────
struct TrashTile: View {
    @ViewState private var targeted = false

    var body: some View {
        TileBox(active: targeted) {
            Image(systemName: "trash").font(.system(size: 19))
        }
        .onTapGesture { NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash")) }
        .help("Trash: click to open it; drop files here to move them to the Trash")
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            loadURLs(providers) { urls in if !urls.isEmpty { NSWorkspace.shared.recycle(urls) { _, _ in } } }
            return true
        }
        .contextMenu {
            Button("Open Trash") { NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash")) }
            Divider()
            StripMenu()
        }
    }
}

/// What is in a pinned folder, newest first (like a Dock stack).
struct FolderList: View {
    let folder: URL

    var body: some View {
        let files = FolderList.contents(of: folder)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(FileManager.default.displayName(atPath: folder.path)).font(.headline)
                Spacer()
                Button("Open in Finder") { NSWorkspace.shared.open(folder) }
            }
            if files.isEmpty { Text("This folder is empty.").font(.caption).foregroundStyle(.secondary) }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(files, id: \.self) { FileRow(path: $0) }
                }
            }
            .frame(maxHeight: 360)
        }
        .padding(12).frame(width: 300)
    }

    /// Visible files and folders, most recently changed first, at most 60.
    static func contents(of folder: URL) -> [String] {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        let dated = urls.map { ($0, (try? $0.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast) }
        return dated.sorted { $0.1 > $1.1 }.prefix(60).map { $0.0.path }
    }
}
