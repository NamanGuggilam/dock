import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The launcher: every app on the Mac as a full-screen grid over blurred glass (what Launchpad was). Type to
/// search (initials work: "gc" finds Google Chrome; sums are answered), arrows and Return to open, Esc to close.
/// Opened from the Apps button, or with Option-Space from anywhere. (Command-Space is the Claude bar: Bar.swift.)

struct AppEntry: Identifiable, Equatable {
    let path: String
    let name: String
    /// The kind macOS files it under ("Developer Tools", "Games"), from the app's own Info.plist; "Other" if none.
    let kind: String
    var id: String { path }
}

enum AppCatalog {
    static let roots = ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]

    /// Every app in the usual places (one folder deep, so Utilities is included), by name, one entry per app.
    static func scan(roots: [String] = roots) -> [AppEntry] {
        var seen = Set<String>()
        var out: [AppEntry] = []
        func add(_ path: String) {
            let name = appName(path)
            guard seen.insert(name.lowercased()).inserted else { return }
            out.append(AppEntry(path: path, name: name, kind: kind(of: path)))
        }
        for root in roots {
            for item in (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? [] where !item.hasPrefix(".") {
                let path = root + "/" + item
                if item.hasSuffix(".app") { add(path); continue }
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }
                for sub in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] where sub.hasSuffix(".app") { add(path + "/" + sub) }
            }
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func kind(of path: String) -> String {
        let plist = NSDictionary(contentsOfFile: path + "/Contents/Info.plist")
        return kindLabel(plist?["LSApplicationCategoryType"] as? String)
    }

    /// "public.app-category.developer-tools" reads "Developer Tools".
    static func kindLabel(_ category: String?) -> String {
        guard let last = category?.split(separator: ".").last, !last.isEmpty else { return "Other" }
        return last.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// How well `query` matches an app name: nil for no match, lower is better. The name starting with it beats a
    /// word starting with it, which beats initials ("gc" for Google Chrome), which beats it appearing anywhere.
    static func rank(_ query: String, name: String) -> Int? {
        let q = query.lowercased().filter { !$0.isWhitespace }
        guard !q.isEmpty else { return 0 }
        let n = name.lowercased()
        let words = n.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if n.filter({ !$0.isWhitespace }).hasPrefix(q) { return 0 }
        if words.contains(where: { $0.hasPrefix(q) }) { return 1 }
        if String(words.compactMap(\.first)).hasPrefix(q) { return 2 }
        if n.contains(q) { return 3 }
        return nil
    }

    static func search(_ query: String, in apps: [AppEntry]) -> [AppEntry] {
        var ranked: [(rank: Int, app: AppEntry)] = []
        for app in apps {
            if let r = rank(query, name: app.name) { ranked.append((r, app)) }
        }
        ranked.sort { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            return a.app.name.localizedCaseInsensitiveCompare(b.app.name) == .orderedAscending
        }
        return ranked.map { $0.app }
    }
}

/// A small, safe calculator for the search box: + - * / and brackets on decimal numbers. nil when the text is not
/// a sum (a plain number is not one).
enum Sum {
    static func answer(_ text: String) -> String? {
        let chars = Array(text.replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/").filter { !$0.isWhitespace })
        guard chars.contains(where: { "+-*/".contains($0) }), chars.allSatisfy({ $0.isNumber || "+-*/().".contains($0) }) else { return nil }
        var i = 0
        func number() -> Double? {
            if i < chars.count, chars[i] == "(" {
                i += 1
                guard let v = expr(), i < chars.count, chars[i] == ")" else { return nil }
                i += 1
                return v
            }
            if i < chars.count, chars[i] == "-" {
                i += 1
                return number().map { -$0 }
            }
            let start = i
            while i < chars.count, chars[i].isNumber || chars[i] == "." { i += 1 }
            return start == i ? nil : Double(String(chars[start..<i]))
        }
        func term() -> Double? {
            guard var v = number() else { return nil }
            while i < chars.count, chars[i] == "*" || chars[i] == "/" {
                let op = chars[i]
                i += 1
                guard let r = number() else { return nil }
                if op == "/" && r == 0 { return nil }
                v = op == "*" ? v * r : v / r
            }
            return v
        }
        func expr() -> Double? {
            guard var v = term() else { return nil }
            while i < chars.count, chars[i] == "+" || chars[i] == "-" {
                let op = chars[i]
                i += 1
                guard let r = term() else { return nil }
                v = op == "+" ? v + r : v - r
            }
            return v
        }
        guard let v = expr(), i == chars.count, v.isFinite else { return nil }
        return v == v.rounded() && abs(v) < 1e15 ? String(Int(v)) : String(format: "%.6g", v)
    }
}

final class LauncherModel: ObservableObject {
    static let shared = LauncherModel()
    static let columns = 7
    @Published var query = "" {
        didSet {
            selection = 0
            if query != oldValue { reply = nil; replyFailed = false; outcomes = [] }
        }
    }
    @Published var selection = 0
    @Published var byKind = false
    /// Claude: thinking, and its last answer with what it did.
    @Published var asking = false
    @Published var reply: Assistant.Reply?
    @Published var replyFailed = false
    /// How each thing Claude (or the bar itself) did went, in order.
    @Published var outcomes: [String] = []
    /// Research mode: the folder Claude will work in (nil until chosen: the first research folder).
    @Published var researchFolder: String?
    @Published private(set) var apps: [AppEntry] = []
    private var icons: [String: NSImage] = [:]

    func reload() { apps = AppCatalog.scan() }

    var results: [AppEntry] { AppCatalog.search(query, in: apps) }

    func icon(_ path: String) -> NSImage {
        if let i = icons[path] { return i }
        let i = NSWorkspace.shared.icon(forFile: path)
        icons[path] = i
        return i
    }

    /// Is this something to ask Claude, not an app to open? More than one word and not a sum, or it ends with "?",
    /// or no app matches it at all.
    static func isQuestion(_ query: String, matches: Int) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2, Sum.answer(q) == nil else { return false }
        if q.hasSuffix("?") || matches == 0 { return true }
        return q.split(separator: " ").count >= 3
    }

    /// "research <what>" (or "research: <what>"): the request, or nil when the bar holds something else.
    static func researchRequest(_ query: String) -> String? {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.lowercased().hasPrefix("research") else { return nil }
        let rest = q.dropFirst(8).trimmingCharacters(in: CharacterSet(charactersIn: ": ").union(.whitespaces))
        return rest.count >= 8 ? rest : nil
    }

    /// Start a research job from the bar. Returns false when there is no folder to work in.
    func startResearch(_ request: String) -> Bool {
        let folders = Store.shared.config.researchFolders.filter { FileManager.default.fileExists(atPath: $0) }
        guard let folder = researchFolder.flatMap({ folders.contains($0) ? $0 : nil }) ?? folders.first else { return false }
        Research.shared.start(request, folder: folder)
        return true
    }

    /// Ask Claude what was typed; it answers and Ledge does what it says to do. Commands the bar knows by itself
    /// are done at once, without asking.
    func ask() {
        let question = query.trimmingCharacters(in: .whitespaces)
        guard !question.isEmpty, !asking else { return }
        if let local = LocalCommands.parse(question, apps: apps.map(\.name)) {
            reply = local
            replyFailed = false
            outcomes = []
            for a in local.actions { Assistant.perform(a, apps: apps) { [weak self] line in self?.outcomes.append(line) } }
            return
        }
        asking = true
        reply = nil
        replyFailed = false
        let apps = self.apps
        Assistant.ask(question, apps: apps) { [weak self] r in
            guard let self, self.query.trimmingCharacters(in: .whitespaces) == question else { self?.asking = false; return }
            self.asking = false
            self.reply = r
            self.replyFailed = r == nil
            self.outcomes = []
            for a in r?.actions ?? [] { Assistant.perform(a, apps: apps) { [weak self] line in self?.outcomes.append(line) } }
        }
    }

    func move(_ delta: Int) {
        let n = results.count
        guard n > 0 else { return }
        selection = min(n - 1, max(0, selection + delta))
    }
}

final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class Launcher {
    static let shared = Launcher()
    private var panel: LauncherPanel?
    private var monitor: Any?
    private var hotKey: EventHotKeyRef?
    private let model = LauncherModel.shared

    var isOpen: Bool { panel?.isVisible ?? false }

    func toggle() { isOpen ? close() : open() }

    func open() {
        guard let screen = NSScreen.main else { return }
        Bar.shared.close()
        if panel == nil {
            let p = LauncherPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.level = .modalPanel
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            // The native full-screen blur of whatever is behind (what Launchpad drew on).
            let blur = NSVisualEffectView()
            blur.material = .fullScreenUI
            blur.blendingMode = .behindWindow
            blur.state = .active
            let host = NSHostingView(rootView: LauncherView(close: { [weak self] in self?.close() }).environmentObject(Store.shared))
            host.translatesAutoresizingMaskIntoConstraints = false
            blur.addSubview(host)
            NSLayoutConstraint.activate([host.leadingAnchor.constraint(equalTo: blur.leadingAnchor), host.trailingAnchor.constraint(equalTo: blur.trailingAnchor), host.topAnchor.constraint(equalTo: blur.topAnchor), host.bottomAnchor.constraint(equalTo: blur.bottomAnchor)])
            p.contentView = blur
            panel = p
        }
        model.reload()
        model.query = ""
        panel?.setFrame(screen.frame, display: true)
        panel?.alphaValue = 0
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.16; panel?.animator().alphaValue = 1 }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in self?.key(e) ?? e }
    }

    func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; panel.animator().alphaValue = 0 }, completionHandler: { panel.orderOut(nil) })
    }

    /// Arrows move, Return opens (or copies a sum's answer), Esc closes; everything else is typing.
    private func key(_ e: NSEvent) -> NSEvent? {
        guard isOpen else { return e }
        switch Int(e.keyCode) {
        case kVK_Escape:
            if model.query.isEmpty { close() } else { model.query = "" }
            return nil
        case kVK_LeftArrow: model.move(-1); return nil
        case kVK_RightArrow: model.move(1); return nil
        case kVK_UpArrow: model.move(-LauncherModel.columns); return nil
        case kVK_DownArrow: model.move(LauncherModel.columns); return nil
        case kVK_Return, kVK_ANSI_KeypadEnter:
            // "research ...": hand it to Claude as a background job and get out of the way.
            if Assistant.available, let request = LauncherModel.researchRequest(model.query) {
                if model.startResearch(request) { close() } else { model.replyFailed = true }
                return nil
            }
            // A command the bar knows by itself is done at once.
            if LocalCommands.parse(model.query, apps: model.apps.map(\.name)) != nil {
                model.ask()
                return nil
            }
            // Shift-Return always asks Claude; Return asks when what was typed reads as a question, not an app.
            if Assistant.available, e.modifierFlags.contains(.shift) || LauncherModel.isQuestion(model.query, matches: model.results.count) {
                model.ask()
                return nil
            }
            if let sum = Sum.answer(model.query) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(sum, forType: .string)
            } else if model.results.indices.contains(model.selection) {
                openApp(model.results[model.selection].path)
            }
            close()
            return nil
        default: return e
        }
    }

    private var commandKey: EventHotKeyRef?
    private var aboutKey: EventHotKeyRef?
    private var handlerInstalled = false

    /// Option-Space opens this grid from anywhere; Command-Space, when asked, opens the Claude bar (Carbon hot
    /// keys: no permission needed).
    func registerHotKeys(commandSpace: Bool) {
        if !handlerInstalled {
            handlerInstalled = true
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var key = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
                let which = key.id
                DispatchQueue.main.async {
                    switch which {
                    case 2: Bar.shared.toggle()
                    case 3: Bar.shared.openAbout()
                    default: Launcher.shared.toggle()
                    }
                }
                return noErr
            }, 1, &spec, nil, nil)
            RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), EventHotKeyID(signature: OSType(0x4C444745), id: 1), GetApplicationEventTarget(), 0, &hotKey)  // 'LDGE'
        }
        if let commandKey { UnregisterEventHotKey(commandKey) }
        if let aboutKey { UnregisterEventHotKey(aboutKey) }
        commandKey = nil
        aboutKey = nil
        if commandSpace {
            RegisterEventHotKey(UInt32(kVK_Space), UInt32(cmdKey), EventHotKeyID(signature: OSType(0x4C444745), id: 2), GetApplicationEventTarget(), 0, &commandKey)
            // Shift-Command-Space: ask about what is in front (macOS 27's "ask Siri about the active window").
            let status = RegisterEventHotKey(UInt32(kVK_Space), UInt32(cmdKey | shiftKey), EventHotKeyID(signature: OSType(0x4C444745), id: 3), GetApplicationEventTarget(), 0, &aboutKey)
            if status != noErr { NSLog("Ledge: Shift-Command-Space could not be registered (\(status))") }
        }
    }
}

struct LauncherView: View {
    var close: () -> Void
    @EnvironmentObject var store: Store
    @ObservedObject var model = LauncherModel.shared
    @ObservedObject var usage = Usage.shared
    @ObservedObject var running = RunningApps.shared
    @ObservedObject var zen = Zen.shared
    @FocusState private var typing: Bool

    private let cell: CGFloat = 132

    var body: some View {
        let results = model.results
        let sum = Sum.answer(model.query)
        VStack(spacing: 22) {
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkle").foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.34))
                    TextField(Assistant.available ? "Ask Claude, search apps, or type \u{201C}research …\u{201D}" : "Search apps, or type a sum", text: $model.query).textFieldStyle(.plain).font(.system(size: 17)).focused($typing)
                    if model.asking { ProgressView().controlSize(.small) }
                    else if Assistant.available && !model.query.isEmpty {
                        Button { model.ask() } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 20)).foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.34)) }
                            .buttonStyle(.plain).help("Ask Claude (Shift-Return)")
                    }
                }
                .padding(.horizontal, 16).frame(width: 520, height: 44)
                .modifier(Glassy(radius: 22))
                Picker("", selection: $model.byKind) {
                    Text("All").tag(false)
                    Text("By kind").tag(true)
                }
                .pickerStyle(.segmented).frame(width: 150).disabled(!model.query.isEmpty)
            }
            if Assistant.available, let request = LauncherModel.researchRequest(model.query) {
                let folders = store.config.researchFolders.filter { FileManager.default.fileExists(atPath: $0) }
                VStack(alignment: .leading, spacing: 8) {
                    Label("Research", systemImage: "sparkles").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.34))
                    Text(request).font(.system(size: 14)).lineLimit(3)
                    if folders.isEmpty {
                        Text("Add a research folder in the Dock Manager (General) first.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        HStack(spacing: 6) {
                            Text("In").font(.caption).foregroundStyle(.secondary)
                            ForEach(folders, id: \.self) { f in
                                let on = (model.researchFolder ?? folders.first) == f
                                Button(URL(fileURLWithPath: f).lastPathComponent) { model.researchFolder = f }.buttonStyle(.bordered).tint(on ? .accentColor : nil).controlSize(.small)
                            }
                        }
                        Text("Return starts it in the background. Claude reads that folder and can search the web; it cannot change files. The answer is saved in Documents, Ledge Research, and listed on the Research tile.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16).frame(width: 640, alignment: .leading)
                .modifier(Glassy(radius: 20))
                .onTapGesture {}
            }
            if model.asking || model.reply != nil || model.replyFailed {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkle").foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.34))
                        Text("Claude").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    if model.asking { Text("Thinking…").foregroundStyle(.secondary) }
                    if model.replyFailed { Text("Claude did not answer. Check that the claude tool is signed in, then try again.").foregroundStyle(.secondary) }
                    if let r = model.reply {
                        Text(r.say).font(.system(size: 15)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        ForEach(Array(model.outcomes.enumerated()), id: \.offset) { _, line in
                            Label(line, systemImage: line.hasPrefix("Could not") || line.hasPrefix("No contact") ? "exclamationmark.triangle" : "checkmark.circle").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(16).frame(width: 640, alignment: .leading)
                .modifier(Glassy(radius: 20))
                .onTapGesture {}  // a click on the answer does not close the launcher
            }
            if let sum {
                Text("= \(sum)").font(.system(size: 30, weight: .semibold, design: .rounded)).padding(.horizontal, 22).padding(.vertical, 10).modifier(Glassy(radius: 18))
                Text("Return copies it").font(.caption).foregroundStyle(.secondary)
            }
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 26) {
                        if model.query.isEmpty && !model.byKind {
                            let top = Usage.mostUsed(usage.counts, excluding: [], limit: 30)
                            // Only apps that are in the grid (not system helpers that happened to come to the front).
                            let known = top.compactMap { p in model.apps.first { $0.path == p } }
                            if !known.isEmpty { section("Most used", Array(known.prefix(LauncherModel.columns)), selectable: false) }
                        }
                        if model.byKind && model.query.isEmpty {
                            let groups = Dictionary(grouping: results, by: \.kind)
                            ForEach(groups.keys.sorted { ($0 == "Other" ? "~" : $0) < ($1 == "Other" ? "~" : $1) }, id: \.self) { kind in
                                section(kind, groups[kind] ?? [], selectable: false)
                            }
                        } else {
                            section(model.query.isEmpty ? "All apps" : "\(results.count) found", results, selectable: true)
                        }
                    }
                    .frame(width: cell * CGFloat(LauncherModel.columns))
                    .padding(.bottom, 60)
                }
                .onChange(of: model.selection) { _, i in if results.indices.contains(i) { proxy.scrollTo(results[i].id) } }
            }
        }
        .padding(.top, 70)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { close() }  // a click on the empty glass
        .onAppear { typing = true }
    }

    private func section(_ title: String, _ apps: [AppEntry], selectable: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase).padding(.leading, 12)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell), spacing: 0), count: LauncherModel.columns), spacing: 14) {
                ForEach(Array(apps.enumerated()), id: \.element.id) { i, app in
                    let resting = zen.on && Zen.blocks(app.name, list: store.config.zenApps)
                    Button {
                        if !resting {
                            openApp(app.path)
                            close()
                        }
                    } label: {
                        VStack(spacing: 6) {
                            Image(nsImage: model.icon(app.path)).resizable().frame(width: 72, height: 72)
                            Text(app.name).font(.system(size: 12)).lineLimit(1).frame(width: cell - 14)
                            Circle().fill(Color.primary.opacity(running.paths.contains(app.path) ? 0.7 : 0)).frame(width: 4, height: 4)
                        }
                        .padding(.vertical, 8).frame(width: cell - 6)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(selectable && i == model.selection && !model.query.isEmpty ? 0.14 : 0)))
                        .opacity(resting ? 0.3 : 1)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(resting ? "Resting while Zen is on" : app.name)
                    .contextMenu {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)]) }
                        Button(store.isFavourite(app.path) ? "Remove from Favourites" : "Add to Favourites") { store.setFavourite(app.path, !store.isFavourite(app.path)) }
                    }
                    .id(selectable ? app.id : app.id + title)
                }
            }
        }
    }
}

/// A Liquid Glass capsule or card (frosted before macOS 26).
struct Glassy: ViewModifier {
    let radius: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.ultraThinMaterial, in: shape)
        }
    }
}
