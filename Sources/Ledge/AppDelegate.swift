import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var strip: StripController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        strip = StripController(store: Store.shared)
        strip?.show()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
