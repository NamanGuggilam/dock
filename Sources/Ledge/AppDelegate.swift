import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var docks: DockManager?
    private var signals: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let store = Store.shared
        if store.config.replaceDock { DockControl.hide() }
        Badges.shared.set(on: store.config.badges)
        NowPlaying.shared.start()
        Remote.start()
        Planner.shared.start()
        docks = DockManager(store: store)
        let env = ProcessInfo.processInfo.environment
        if let path = env["LEDGE_DIM_TEST"] { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { ZenDim.shared.probe(to: path) } }
        if let log = env["LEDGE_CLICKTEST"] {
            // Open, switch between and close tiles on the main dock: every click must change what is open.
            docks?.main?.clickTest(indexes: [0, 1, 0, 0, 1, 1, 2, 2, 3, 3], log: log)
        }
        if store.config.commandSpace { SpotlightKey.take() }
        Launcher.shared.registerHotKeys(commandSpace: store.config.commandSpace)
        if env["LEDGE_LAUNCHER"] != nil { Launcher.shared.open() }
        if env["LEDGE_BAR"] != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { Bar.shared.open(mode: BarMode(rawValue: Int(env["LEDGE_BAR_MODE"] ?? "") ?? 0) ?? .all) } }
        if let shot = env["LEDGE_BAR_SHOT"] { Bar.shared.save(to: shot, query: env["LEDGE_BAR_QUERY"] ?? "", mode: BarMode(rawValue: Int(env["LEDGE_BAR_MODE"] ?? "") ?? 0) ?? .all, answer: env["LEDGE_BAR_ANSWER"]) }
        if let shot = env["LEDGE_FAN_SHOT"] { Fan.shared.save(folder: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0], to: shot) }
        if let f = env["LEDGE_FAN"] { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { Fan.shared.toggle(folder: URL(fileURLWithPath: f)) } }
        if env["LEDGE_GALLERY"] != nil { WidgetGallery.shared.show() }
        if let shot = env["LEDGE_PLAN_SHOT"] { PlanWindow.save(to: shot) }
        if let shot = env["LEDGE_GALLERY_SHOT"] { WidgetGallery.shared.save(to: shot) }
        if env["LEDGE_SETTINGS"] != nil { SettingsWindow.shared.show(dock: nil) }
        // Being stopped from outside (a rebuild, a log out) must still give the Mac's Dock back.
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { NSApp.terminate(nil) }
            src.resume()
            signals.append(src)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        DockControl.restore()
        SpotlightKey.giveBack()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
