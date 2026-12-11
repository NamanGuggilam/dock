import AppKit
import Combine
import SwiftUI

/// A borderless panel that never takes the app you are in out of focus, shown on every desktop.
final class StripPanel: NSPanel {
    override var canBecomeKey: Bool { true }  // the weather city field needs typing
    override var canBecomeMain: Bool { false }
}

/// Owns the panel: its size follows the number of tiles, its place follows the chosen edge.
final class StripController {
    private let store: Store
    private let panel: StripPanel
    private var bag = Set<AnyCancellable>()

    static let pad: CGFloat = 8
    /// How long the pointer must be away before the strip hides (short: it should feel like letting go).
    static let hideDelay: TimeInterval = 0.12
    static let margin: CGFloat = 8

    init(store: Store) {
        self.store = store
        panel = StripPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false  // the glass draws its own edge and shadow
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        // Clicks act without the panel first having to become the key window.
        panel.becomesKeyOnlyIfNeeded = true
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let host = FirstClickHostingView(rootView: StripView().environmentObject(store))
        host.sizingOptions = []
        panel.contentView = host

        store.$config.receive(on: RunLoop.main).sink { [weak self] _ in self?.layout() }.store(in: &bag)
        StripMetrics.shared.$content.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.layout() }.store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification).sink { [weak self] _ in self?.layout() }.store(in: &bag)
    }

    func show() {
        layout()
        panel.orderFrontRegardless()
    }

    /// For checking clicks while building (LEDGE_CLICKTEST=<log file>): click the tiles at `indexes` one after the
    /// other through the window's real event path, and write down how many popovers are open after each click.
    func clickTest(indexes: [Int], log: String) {
        let c = store.config
        var lines: [String] = []
        func popovers() -> Int { NSApp.windows.filter { $0 !== panel && $0.isVisible && $0.className.contains("Popover") }.count }
        func click(_ n: Int) {
            guard n < indexes.count else {
                let visible = NSApp.windows.filter { $0 !== panel && $0.isVisible }.map(\.className)
                lines.append("visible windows left: \(visible)")
                lines.append("strip held open: \(NSApp.windows.contains { $0 !== panel && StripController.holdsStripOpen($0) })")
                try? lines.joined(separator: "\n").write(toFile: log, atomically: true, encoding: .utf8)
                return
            }
            let along = StripController.pad + CGFloat(indexes[n]) * (CGFloat(c.tile) + CGFloat(c.gap)) + CGFloat(c.tile) / 2
            let across = panel.frame.height / 2
            let point = c.edge.vertical ? NSPoint(x: panel.frame.width / 2, y: panel.frame.height - along) : NSPoint(x: along, y: across)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) {
                    panel.sendEvent(e)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                lines.append("click tile \(indexes[n]): \(popovers()) popover(s) open")
                click(n + 1)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { click(0) }
    }

    /// The strip's length along its edge: what its tiles need, capped to what the screen has room for.
    static func length(content: CGFloat, available: CGFloat) -> CGFloat {
        min(max(content, 0), available - margin * 2)
    }

    /// Where the strip sits when shown.
    private var shownFrame: NSRect = .zero
    private var revealed = true
    private var outsideSince: Date?
    private var watcher: Timer?

    private func layout() {
        guard let screen = NSScreen.main else { return }
        let c = store.config
        // With the Mac's Dock out of the way the whole screen below the menu bar is ours to sit on.
        let area = screen.visibleFrame
        let thick = CGFloat(c.tile) + StripController.pad * 2
        let content = c.edge.vertical ? StripMetrics.shared.content.height : StripMetrics.shared.content.width
        let long = StripController.length(content: content > 0 ? content : thick, available: c.edge.vertical ? area.height : area.width)
        let frame = StripController.place(edge: c.edge, align: c.align, long: long, thick: thick, in: area)
        shownFrame = frame.integral
        panel.level = c.aboveWindows || store.rest != .shown ? .floating : NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
        if store.rest == .shown { revealed = true }
        StripMetrics.shared.collapsed = !revealed && store.rest == .button
        apply(animated: panel.isVisible)
        watch(store.rest != .shown)
    }

    /// A strip of `long` by `thick` on an edge of `area`, at the start, centre or end of that edge.
    static func place(edge: Edge, align: Align, long: CGFloat, thick: CGFloat, in area: NSRect) -> NSRect {
        let m = margin
        let room = (edge.vertical ? area.height : area.width) - long
        // Start is the left (or the top, on a side edge).
        let along: CGFloat = align == .center ? room / 2 : (align == .start) != edge.vertical ? m : room - m
        switch edge {
        case .left: return NSRect(x: area.minX + m, y: area.minY + along, width: thick, height: long)
        case .right: return NSRect(x: area.maxX - m - thick, y: area.minY + along, width: thick, height: long)
        case .top: return NSRect(x: area.minX + along, y: area.maxY - m - thick, width: long, height: thick)
        case .bottom: return NSRect(x: area.minX + along, y: area.minY + m, width: long, height: thick)
        }
    }

    /// The frame for the current state: in place; slid off its edge; or shrunk to a button where the strip starts.
    private func targetFrame() -> NSRect {
        guard !revealed, let screen = NSScreen.main else { return shownFrame }
        var f = shownFrame
        if store.rest == .button {
            let side = min(f.width, f.height)
            let c = store.config
            let room = (c.edge.vertical ? f.height : f.width) - side
            let along: CGFloat = c.align == .center ? room / 2 : (c.align == .start) != c.edge.vertical ? 0 : room
            return c.edge.vertical ? NSRect(x: f.minX, y: f.minY + along, width: side, height: side) : NSRect(x: f.minX + along, y: f.minY, width: side, height: side)
        }
        switch store.config.edge {
        case .left: f.origin.x = screen.frame.minX - f.width
        case .right: f.origin.x = screen.frame.maxX
        case .top: f.origin.y = screen.frame.maxY
        case .bottom: f.origin.y = screen.frame.minY - f.height
        }
        return f
    }

    private func apply(animated: Bool) {
        let frame = targetFrame()
        let button = store.rest == .button
        let alpha: CGFloat = revealed || button ? 1 : 0
        panel.ignoresMouseEvents = !revealed && !button
        StripMetrics.shared.collapsed = !revealed && button
        guard animated else {
            panel.setFrame(frame, display: true)
            panel.alphaValue = alpha
            return
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
            panel.animator().alphaValue = alpha
        }
    }

    /// Auto-hide: look at where the pointer is a few times a second (no permission needed for that).
    private func watch(_ on: Bool) {
        if !on {
            watcher?.invalidate()
            watcher = nil
            return
        }
        guard watcher == nil else { return }
        watcher = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
        watcher?.tolerance = 0.01
    }

    private func tick() {
        guard let screen = NSScreen.main else { return }
        let p = NSEvent.mouseLocation
        // A popover, a menu or the settings window of ours being open keeps the strip up.
        let busy = NSApp.windows.contains { $0 !== panel && StripController.holdsStripOpen($0) }
        let want = !revealed && store.rest == .button ? busy || targetFrame().insetBy(dx: -4, dy: -4).contains(p) : StripController.shouldShow(pointer: p, strip: shownFrame, screen: screen.frame, edge: store.config.edge, revealed: revealed, busy: busy)
        if want {
            outsideSince = nil
            if !revealed {
                revealed = true
                apply(animated: true)
            }
        } else if revealed {
            if outsideSince == nil { outsideSince = Date() }
            if Date().timeIntervalSince(outsideSince!) > StripController.hideDelay {
                revealed = false
                apply(animated: true)
            }
        }
    }

    /// Does this window of ours keep the strip up? Only the ones you are actually using: a tile's popover, a menu,
    /// the settings window, the launcher, an open-file sheet. Not the invisible helper windows macOS leaves behind
    /// after you type in a text field (counting those made the strip stop hiding).
    static func holdsStripOpen(_ w: NSWindow) -> Bool {
        guard w.isVisible, w.alphaValue > 0.01, w.frame.width > 1, w.frame.height > 1 else { return false }
        return holdsStripOpen(className: w.className, titled: w.styleMask.contains(.titled))
    }

    static func holdsStripOpen(className: String, titled: Bool) -> Bool {
        if titled { return true }  // the settings window, an open panel
        return ["Popover", "Menu", "LauncherPanel"].contains { className.contains($0) }
    }

    /// Hidden: show when the pointer touches the screen edge along the strip's span. Shown: stay while the pointer
    /// is on the strip or between it and the edge, or while something of ours is open.
    static func shouldShow(pointer p: NSPoint, strip: NSRect, screen: NSRect, edge: Edge, revealed: Bool, busy: Bool) -> Bool {
        if busy { return true }
        let reach: CGFloat = 3
        let span = strip.insetBy(dx: edge.vertical ? 0 : -60, dy: edge.vertical ? -60 : 0)
        if revealed {
            var keep = strip.insetBy(dx: -3, dy: -3)
            switch edge {
            case .left: keep = keep.union(NSRect(x: screen.minX, y: strip.minY, width: strip.maxX - screen.minX, height: strip.height))
            case .right: keep = keep.union(NSRect(x: strip.minX, y: strip.minY, width: screen.maxX - strip.minX, height: strip.height))
            case .top: keep = keep.union(NSRect(x: strip.minX, y: strip.minY, width: strip.width, height: screen.maxY - strip.minY))
            case .bottom: keep = keep.union(NSRect(x: strip.minX, y: screen.minY, width: strip.width, height: strip.maxY - screen.minY))
            }
            return keep.contains(p)
        }
        switch edge {
        case .left: return p.x <= screen.minX + reach && p.y >= span.minY && p.y <= span.maxY
        case .right: return p.x >= screen.maxX - reach && p.y >= span.minY && p.y <= span.maxY
        case .top: return p.y >= screen.maxY - reach && p.x >= span.minX && p.x <= span.maxX
        case .bottom: return p.y <= screen.minY + reach && p.x >= span.minX && p.x <= span.maxX
        }
    }
}

/// The size the strip's tiles need, measured by the view and read by the controller to size the panel.
final class StripMetrics: ObservableObject {
    static let shared = StripMetrics()
    @Published var content: CGSize = .zero
    /// Shrunk to a single button (Rest.button while the pointer is elsewhere).
    @Published var collapsed = false
}

/// A click on the strip acts at once, even when another app is in front (otherwise the first click only wakes the
/// window and the tile needs a second one).
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
