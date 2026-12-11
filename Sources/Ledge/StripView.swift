import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Without full Xcode, @State is a macro the toolchain cannot expand: this alias is the property wrapper itself.
typealias ViewState = State

/// The strip, in the Dock's order: live tiles, your apps (then other running apps), your folders, the Trash.
/// Files dropped anywhere on it are pinned (apps, folders) or put on the shelf (everything else). Right-click
/// anywhere for the settings.
struct StripView: View {
    @EnvironmentObject var store: Store
    @ObservedObject var running = RunningApps.shared

    var body: some View {
        let tile = store.config.size.points
        let vertical = store.config.edge.vertical
        let layout = vertical ? AnyLayout(VStackLayout(spacing: StripController.gap)) : AnyLayout(HStackLayout(spacing: StripController.gap))
        let extras = RunningApps.extras(running: running.paths, pinned: store.pinnedApps.map(\.path))
        ScrollView(vertical ? .vertical : .horizontal, showsIndicators: false) {
            layout {
                ForEach(store.widgets, id: \.self) { w in
                    widget(w).frame(width: tile, height: tile)
                }
                if !store.widgets.isEmpty { Separator(vertical: vertical, tile: tile) }
                ForEach(store.pinnedApps) { p in
                    AppTile(path: p.path, pinned: p).frame(width: tile, height: tile)
                }
                ForEach(extras, id: \.self) { path in
                    AppTile(path: path, pinned: nil).frame(width: tile, height: tile)
                }
                if !store.pinnedFolders.isEmpty || store.showsTrash { Separator(vertical: vertical, tile: tile) }
                ForEach(store.pinnedFolders) { p in
                    FolderTile(item: p).frame(width: tile, height: tile)
                }
                if store.showsTrash { TrashTile().frame(width: tile, height: tile) }
            }
            .padding(StripController.pad)
            .background(GeometryReader { g in Color.clear.onAppear { StripMetrics.shared.content = g.size }.onChange(of: g.size) { _, size in StripMetrics.shared.content = size } })
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(GlassBackground())
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            loadURLs(providers) { store.add(urls: $0) }
            return true
        }
        .contextMenu { StripMenu() }
    }

    @ViewBuilder private func widget(_ w: Widget) -> some View {
        switch w {
        case .clock: ClockTile()
        case .weather: WeatherTile()
        case .pomodoro: PomodoroTile()
        case .system: SystemTile()
        case .clipboard: ClipboardTile()
        case .awake: AwakeTile()
        case .shelf: ShelfTile()
        case .trash: TrashTile()
        }
    }
}

/// The strip's material: Liquid Glass where the system has it (macOS 26 and later), a blurred material before.
struct GlassBackground: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.ultraThinMaterial, in: shape).overlay(shape.strokeBorder(.white.opacity(0.14)))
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

/// The settings, on a right-click anywhere on the strip.
struct StripMenu: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Button("Add App…") { pick(apps: true) }
        Button("Add Folder…") { pick(apps: false) }
        Divider()
        Menu("Tiles") {
            ForEach(Widget.allCases, id: \.self) { w in
                Toggle(w.label, isOn: Binding(get: { !store.config.hidden.contains(w) }, set: { _ in store.toggle(w) }))
            }
        }
        Menu("Edge") {
            ForEach(Edge.allCases, id: \.self) { e in
                Toggle(e.label, isOn: Binding(get: { store.config.edge == e }, set: { _ in store.config.edge = e }))
            }
        }
        Menu("Size") {
            ForEach(TileSize.allCases, id: \.self) { s in
                Toggle(s.label, isOn: Binding(get: { store.config.size == s }, set: { _ in store.config.size = s }))
            }
        }
        Toggle("Replace the Mac's Dock", isOn: Binding(get: { store.config.replaceDock }, set: { store.setReplaceDock($0) }))
        Toggle("Stay Above Windows", isOn: Binding(get: { store.config.aboveWindows }, set: { store.config.aboveWindows = $0 }))
        Toggle("Open at Login", isOn: Binding(get: { store.launchAtLogin }, set: { store.launchAtLogin = $0 }))
        Divider()
        Button("Quit Ledge") { NSApp.terminate(nil) }
    }

    private func pick(apps: Bool) {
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
        .onTapGesture {
            city = weather.place
            open = true
        }
        .help(weather.temperature == nil ? "Weather: click to set your city" : "\(look.word) in \(weather.place)")
        .popover(isPresented: $open, arrowEdge: .trailing) {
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
        .onTapGesture { open = true }
        .help("Processor \(pct(stats.cpu)), memory \(pct(stats.memory))" + (stats.battery.map { ", battery \(pct($0))" } ?? ""))
        .popover(isPresented: $open, arrowEdge: .trailing) {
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
    @ObservedObject var clips = ClipboardHistory.shared
    @ViewState private var open = false

    var body: some View {
        TileBox {
            VStack(spacing: 2) {
                Image(systemName: "doc.on.clipboard").font(.system(size: 16))
                Text("\(clips.items.count)").font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            }
        }
        .onTapGesture { open = true }
        .help("Clipboard: the last \(ClipboardHistory.limit) things you copied")
        .popover(isPresented: $open, arrowEdge: .trailing) {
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
        .onTapGesture { open = true }
        .help("Shelf: drop files here to hold them; drag them out when you need them")
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            loadURLs(providers) { store.addToShelf($0) }
            return true
        }
        .popover(isPresented: $open, arrowEdge: .trailing) {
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

// ── Apps: yours, and whatever else is running ──────────────────────────────
struct AppTile: View {
    let path: String
    /// nil: running but not kept in Ledge.
    let pinned: Pinned?
    @EnvironmentObject var store: Store
    @ObservedObject var running = RunningApps.shared

    var body: some View {
        let isRunning = running.paths.contains(path)
        let name = FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
        TileBox(active: running.frontmost == path) {
            ZStack(alignment: .bottom) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().aspectRatio(contentMode: .fit).padding(5)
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

    /// Bring the app forward (un-hiding it), or launch it.
    private func open() {
        if let app = RunningApps.instance(at: path) {
            if app.isHidden { app.unhide() }
            app.activate(options: [.activateAllWindows])
        }
        // Opening a running app also brings back a window it has none of (what a Dock click does).
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration())
    }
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
        .onTapGesture { open = true }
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
        .popover(isPresented: $open, arrowEdge: .trailing) { FolderList(folder: item.url) }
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
