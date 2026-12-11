import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var strip: StripController?
    private var signals: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let store = Store.shared
        if store.config.replaceDock { DockControl.hide() }
        strip = StripController(store: store)
        strip?.show()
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
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
