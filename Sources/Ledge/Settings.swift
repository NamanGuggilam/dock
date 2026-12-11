import AppKit
import SwiftUI

/// The settings window (the gear tile, or right-click the strip).
final class SettingsWindow {
    static let shared = SettingsWindow()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 620), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Ledge Settings"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView().environmentObject(Store.shared))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @ViewState private var city = Store.shared.config.city

    var body: some View {
        TabView {
            look.tabItem { Label("Look", systemImage: "sparkles") }
            behaviour.tabItem { Label("Behaviour", systemImage: "slider.horizontal.3") }
            tiles.tabItem { Label("Tiles", systemImage: "square.grid.2x2") }
            apps.tabItem { Label("Apps and Folders", systemImage: "app.badge") }
        }
        .padding(16)
        .frame(width: 560, height: 620)
    }

    private var look: some View {
        Form {
            Section("Material") {
                Picker("Background", selection: $store.config.backdrop) {
                    ForEach(Backdrop.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Tint", isOn: Binding(get: { !store.config.tint.isEmpty }, set: { store.config.tint = $0 ? "#5B8DEF" : "" }))
                if !store.config.tint.isEmpty {
                    ColorPicker("Colour", selection: Binding(get: { store.config.tintColor ?? .blue }, set: { store.config.tint = $0.hex }), supportsOpacity: false)
                    slider("Strength", $store.config.tintStrength, 0.05...1, step: 0.05) { "\(Int(($0 * 100).rounded()))%" }
                }
            }
            Section("Shape") {
                slider("Tile size", $store.config.tile, 36...88, step: 2) { "\(Int($0)) pt" }
                slider("Gap", $store.config.gap, 0...20, step: 1) { "\(Int($0)) pt" }
                slider("Corner", $store.config.radius, 0...44, step: 1) { "\(Int($0)) pt" }
            }
            Section("Place") {
                Picker("Edge", selection: $store.config.edge) { ForEach(Edge.allCases, id: \.self) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
                Picker("Along the edge", selection: $store.config.align) { ForEach(Align.allCases, id: \.self) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
            }
        }
        .formStyle(.grouped)
    }

    private var behaviour: some View {
        Form {
            Section("When the pointer is elsewhere") {
                Picker("Ledge should", selection: $store.config.rest) { ForEach(Rest.allCases, id: \.self) { Text($0.label).tag($0) } }
                Toggle("Stay above windows", isOn: $store.config.aboveWindows).disabled(store.config.rest != .shown)
            }
            Section("The Mac's Dock") {
                Toggle("Replace the Mac's Dock", isOn: Binding(get: { store.config.replaceDock }, set: { store.setReplaceDock($0) }))
                Text("The Mac's own Dock is kept hidden while Ledge runs, and comes back when you turn this off or quit Ledge.").font(.caption).foregroundStyle(.secondary)
                Toggle("Open Ledge at login", isOn: Binding(get: { store.launchAtLogin }, set: { store.launchAtLogin = $0 }))
            }
            Section("Launcher") {
                Toggle("Command-Space opens the launcher", isOn: Binding(get: { store.config.commandSpace }, set: { store.setCommandSpace($0) }))
                Text("That shortcut is Spotlight's, so Spotlight's is switched off while this is on, and comes back when you turn it off or quit Ledge. Option-Space always opens the launcher.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Zen") {
                Toggle("Zen is on", isOn: Binding(get: { Zen.shared.on }, set: { on in if on != Zen.shared.on { Zen.shared.toggle() } }))
                Toggle("Ask Claude which sites and apps a task needs", isOn: $store.config.zenAsk)
                TextField("Apps closed in Zen", text: Binding(get: { store.config.zenApps.joined(separator: ", ") }, set: { store.config.zenApps = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }), axis: .vertical)
                Text("Zen quiets Ledge, Lumen and NotchPad together. Apps whose name has one of these words are closed while it is on. Lumen has its own list of sites.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Badges") {
                Toggle("Show notification badges on apps", isOn: Binding(get: { store.config.badges }, set: { on in
                    store.config.badges = on
                    if on && !Badges.shared.trusted { Badges.shared.askPermission() }
                    Badges.shared.set(on: on)
                }))
                Text("macOS only lets Ledge read badges with Accessibility permission (System Settings, Privacy & Security, Accessibility). Apple's own apps such as Mail and Messages may not report one.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Focus timer") {
                Stepper("Focus for \(store.config.focusMinutes) minutes", value: $store.config.focusMinutes, in: 5...120, step: 5)
                Stepper("Break for \(store.config.breakMinutes) minutes", value: $store.config.breakMinutes, in: 1...30)
            }
            Section("Weather") {
                HStack {
                    TextField("City", text: $city).onSubmit { Weather.shared.setCity(city) }
                    Button("Set") { Weather.shared.setCity(city) }
                }
                Text("The city name is sent to Open-Meteo to get its weather. Nothing else leaves your Mac.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button("Quit Ledge") { NSApp.terminate(nil) }
            }
        }
        .formStyle(.grouped)
    }

    private var tiles: some View {
        Form {
            Section("Show on Ledge") {
                ForEach(Widget.allCases, id: \.self) { w in
                    Toggle(w.label, isOn: Binding(get: { !store.config.hidden.contains(w) }, set: { _ in store.toggle(w) }))
                }
            }
            Section("App icons on Ledge itself") {
                Picker("Show", selection: $store.config.appsOnStrip) { ForEach(AppsOnStrip.allCases, id: \.self) { Text($0.label).tag($0) } }
                Text("The Apps and Open buttons always hold every app, so the strip can stay short.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var apps: some View {
        Form {
            Section("Favourite apps") {
                ForEach(store.pinnedApps) { p in row(p, among: store.pinnedApps) }
                Button("Add App…") { pickToAdd(apps: true, into: store) }
            }
            Section("Folders") {
                ForEach(store.pinnedFolders) { p in row(p, among: store.pinnedFolders) }
                Button("Add Folder…") { pickToAdd(apps: false, into: store) }
            }
        }
        .formStyle(.grouped)
    }

    private func row(_ p: Pinned, among group: [Pinned]) -> some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: p.path)).resizable().frame(width: 22, height: 22)
            Text(p.name).lineLimit(1)
            Spacer()
            Button { store.move(p, by: -1) } label: { Image(systemName: "chevron.up") }.disabled(group.first == p).help("Move earlier")
            Button { store.move(p, by: 1) } label: { Image(systemName: "chevron.down") }.disabled(group.last == p).help("Move later")
            Button { store.unpin(p) } label: { Image(systemName: "minus.circle") }.help("Remove")
        }
        .buttonStyle(.borderless)
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double, _ format: @escaping (Double) -> String) -> some View {
        HStack {
            Text(title)
            Slider(value: value, in: range, step: step)
            Text(format(value.wrappedValue)).monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
        }
    }
}
