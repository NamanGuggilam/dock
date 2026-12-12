import AppKit
import Combine
import SwiftUI

/// A borderless panel that never takes the app you are in out of focus, shown on every desktop.
final class StripPanel: NSPanel {
    override var canBecomeKey: Bool { true }  // text fields in tiles need typing
    override var canBecomeMain: Bool { false }
}

/// A click on a dock acts at once, even when another app is in front.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// What a dock's view and its window tell each other.
final class StripMetrics: ObservableObject {
    /// The size the dock's tiles need.
    @Published var content: CGSize = .zero
    /// Shrunk to a single button (Rest.button while the pointer is elsewhere).
    @Published var collapsed = false
    /// The screen edge the dock is on or nearest to (popovers open away from it).
    @Published var edge: Edge = .bottom
}

/// One dock's window: its size follows its tiles; its place is an edge (pinned) or wherever it was dragged
/// (floating); it can hide or shrink to a button while the pointer is elsewhere.
final class StripController {
    let id: UUID
    private let store: Store
    private let panel: StripPanel
    let metrics = StripMetrics()
    private var bag = Set<AnyCancellable>()

    static let margin: CGFloat = 8
    /// How long the pointer must be away before a dock hides (short: it should feel like letting go).
    static let hideDelay: TimeInterval = 0.12

    /// Where the dock sits when shown.
    private var shownFrame: NSRect = .zero
    private var revealed = true
    private var outsideSince: Date?
    private var watcher: Timer?
    /// The frame Ledge itself last set, to tell a drag by hand from our own moves.
    private var placed: NSRect = .zero

    init(store: Store, id: UUID) {
        self.store = store
        self.id = id
        panel = StripPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false  // the glass draws its own edge and shadow
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let host = FirstClickHostingView(rootView: StripView(dockID: id, metrics: metrics).environmentObject(store))
        host.sizingOptions = []
        panel.contentView = host

        store.$config.receive(on: RunLoop.main).sink { [weak self] _ in self?.layout() }.store(in: &bag)
        metrics.$content.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.layout() }.store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification).sink { [weak self] _ in self?.layout() }.store(in: &bag)
        // A floating dock dragged by hand remembers where it was put.
        NotificationCenter.default.publisher(for: NSWindow.didMoveNotification, object: panel).sink { [weak self] _ in self?.moved() }.store(in: &bag)
    }

    func show() {
        layout()
        panel.orderFrontRegardless()
    }

    func close() {
        watcher?.invalidate()
        panel.orderOut(nil)
    }

    private var rest: Rest {
        guard let d = store.dock(id), !Store.forceShown else { return .shown }
        // Hiding off an edge needs an edge: a floating dock can only stay or shrink.
        return d.floating && d.rest == .hide ? .shown : d.rest
    }

    /// A dock's length along its direction: what its tiles need, capped to what the screen has room for.
    static func length(content: CGFloat, available: CGFloat) -> CGFloat {
        min(max(content, 0), available - margin * 2)
    }

    /// A pinned dock of `long` by `thick` on an edge of `area`, at the start, centre or end of that edge.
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

    /// A floating dock's frame: at its saved corner (or a default spot until it has one), kept on the screen.
    static func float(x: Double?, y: Double?, size: NSSize, in area: NSRect, slot: Int) -> NSRect {
        let dx = x.map { CGFloat($0) } ?? area.minX + 40 + CGFloat(slot % 3) * (area.width / 3)
        let dy = y.map { CGFloat($0) } ?? area.maxY - size.height - 40 - CGFloat(slot / 3) * 110
        let cx = min(max(dx, area.minX), max(area.minX, area.maxX - size.width))
        let cy = min(max(dy, area.minY), max(area.minY, area.maxY - size.height))
        return NSRect(x: cx, y: cy, width: size.width, height: size.height)
    }

    /// The edge a floating dock is nearest to, for which way its popovers open.
    static func nearestEdge(of frame: NSRect, in area: NSRect, vertical: Bool) -> Edge {
        vertical ? (frame.midX < area.midX ? .left : .right) : (frame.midY < area.midY ? .bottom : .top)
    }

    private func layout() {
        guard let screen = NSScreen.main, let d = store.dock(id) else { return }
        let area = screen.visibleFrame
        let thick = CGFloat(d.style.tile + d.style.pad * 2)
        let vertical = d.isVertical
        let content = vertical ? metrics.content.height : metrics.content.width
        let long = StripController.length(content: content > 0 ? content : thick, available: vertical ? area.height : area.width)
        if d.floating {
            let slot = max(0, (store.config.docks.filter(\.floating).firstIndex { $0.id == id } ?? 0))
            let size = vertical ? NSSize(width: thick, height: long) : NSSize(width: long, height: thick)
            shownFrame = StripController.float(x: d.x, y: d.y, size: size, in: area, slot: slot).integral
            metrics.edge = StripController.nearestEdge(of: shownFrame, in: area, vertical: vertical)
        } else {
            shownFrame = StripController.place(edge: d.edge, align: d.align, long: long, thick: thick, in: area).integral
            metrics.edge = d.edge
        }
        panel.isMovableByWindowBackground = d.floating
        panel.level = d.aboveWindows || rest != .shown ? .floating : NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
        if rest == .shown { revealed = true }
        apply(animated: panel.isVisible)
        watch(rest != .shown)
    }

    /// The dock was moved: if that was a drag by hand (not our own layout), remember the new corner.
    private func moved() {
        guard let d = store.dock(id), d.floating, revealed else { return }
        let f = panel.frame
        guard abs(f.minX - placed.minX) > 0.5 || abs(f.minY - placed.minY) > 0.5 else { return }
        placed = f
        store.update(id) {
            $0.x = Double(f.minX)
            $0.y = Double(f.minY)
        }
    }

    /// The frame for the current state: in place; slid off its edge; or shrunk to a button where the dock starts.
    private func targetFrame() -> NSRect {
        guard !revealed, let screen = NSScreen.main, let d = store.dock(id) else { return shownFrame }
        var f = shownFrame
        if rest == .button {
            let side = min(f.width, f.height)
            let room = (d.isVertical ? f.height : f.width) - side
            let along: CGFloat = d.floating ? (d.isVertical ? room : 0) : d.align == .center ? room / 2 : (d.align == .start) != d.isVertical ? 0 : room
            return d.isVertical ? NSRect(x: f.minX, y: f.minY + along, width: side, height: side) : NSRect(x: f.minX + along, y: f.minY, width: side, height: side)
        }
        switch d.edge {
        case .left: f.origin.x = screen.frame.minX - f.width
        case .right: f.origin.x = screen.frame.maxX
        case .top: f.origin.y = screen.frame.maxY
        case .bottom: f.origin.y = screen.frame.minY - f.height
        }
        return f
    }

    private func apply(animated: Bool) {
        let frame = targetFrame()
        let button = rest == .button
        let alpha: CGFloat = revealed || button ? 1 : 0
        panel.ignoresMouseEvents = !revealed && !button
        metrics.collapsed = !revealed && button
        placed = frame
        guard animated, frame != panel.frame || alpha != panel.alphaValue else {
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

    /// Hiding: look at where the pointer is a few times a second (no permission needed for that).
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
        guard let screen = NSScreen.main, let d = store.dock(id) else { return }
        let p = NSEvent.mouseLocation
        // A popover, a menu or a window of ours being used keeps the dock up.
        let busy = NSApp.windows.contains { !($0 is StripPanel) && StripController.holdsStripOpen($0) }
        let want = !revealed && rest == .button ? busy || targetFrame().insetBy(dx: -4, dy: -4).contains(p) : StripController.shouldShow(pointer: p, strip: shownFrame, screen: screen.frame, edge: d.floating ? metrics.edge : d.edge, revealed: revealed, busy: busy, toEdge: !d.floating)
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

    /// Does this window of ours keep a dock up? Only the ones you are actually using: a tile's popover, a menu, the
    /// manager window, the launcher, an open-file sheet. Not the invisible helper windows macOS leaves behind after
    /// you type in a text field (counting those made the dock stop hiding).
    static func holdsStripOpen(_ w: NSWindow) -> Bool {
        guard w.isVisible, w.alphaValue > 0.01, w.frame.width > 1, w.frame.height > 1 else { return false }
        return holdsStripOpen(className: w.className, titled: w.styleMask.contains(.titled))
    }

    static func holdsStripOpen(className: String, titled: Bool) -> Bool {
        if titled { return true }  // the manager window, an open panel
        return ["Popover", "Menu", "LauncherPanel", "FanPanel"].contains { className.contains($0) }
    }

    /// Hidden: show when the pointer touches the screen edge along the dock's span. Shown: stay while the pointer is
    /// on the dock or (for a pinned dock) between it and the edge, or while something of ours is open.
    static func shouldShow(pointer p: NSPoint, strip: NSRect, screen: NSRect, edge: Edge, revealed: Bool, busy: Bool, toEdge: Bool = true) -> Bool {
        if busy { return true }
        let reach: CGFloat = 3
        let span = strip.insetBy(dx: edge.vertical ? 0 : -60, dy: edge.vertical ? -60 : 0)
        if revealed {
            var keep = strip.insetBy(dx: -3, dy: -3)
            if toEdge {
                switch edge {
                case .left: keep = keep.union(NSRect(x: screen.minX, y: strip.minY, width: strip.maxX - screen.minX, height: strip.height))
                case .right: keep = keep.union(NSRect(x: strip.minX, y: strip.minY, width: screen.maxX - strip.minX, height: strip.height))
                case .top: keep = keep.union(NSRect(x: strip.minX, y: strip.minY, width: strip.width, height: screen.maxY - strip.minY))
                case .bottom: keep = keep.union(NSRect(x: strip.minX, y: screen.minY, width: strip.width, height: strip.maxY - screen.minY))
                }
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

    /// For checking clicks while building (LEDGE_CLICKTEST=<log file>): click the tiles at `indexes` one after the
    /// other through the window's real event path, and write down how many popovers are open after each click.
    func clickTest(indexes: [Int], log: String) {
        guard let d = store.dock(id) else { return }
        var lines: [String] = []
        let panel = self.panel
        func popovers() -> Int { NSApp.windows.filter { !($0 is StripPanel) && $0.isVisible && $0.className.contains("Popover") }.count }
        func click(_ n: Int) {
            guard n < indexes.count else {
                lines.append("dock held open: \(NSApp.windows.contains { !($0 is StripPanel) && StripController.holdsStripOpen($0) })")
                try? lines.joined(separator: "\n").write(toFile: log, atomically: true, encoding: .utf8)
                return
            }
            let along = CGFloat(d.style.pad) + CGFloat(indexes[n]) * CGFloat(d.style.tile + d.style.gap) + CGFloat(d.style.tile) / 2
            let point = d.isVertical ? NSPoint(x: panel.frame.width / 2, y: panel.frame.height - along) : NSPoint(x: along, y: panel.frame.height / 2)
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
}

/// Keeps one window per visible dock, as docks are added, hidden and removed.
final class DockManager {
    private let store: Store
    private(set) var controllers: [UUID: StripController] = [:]
    private var bag = Set<AnyCancellable>()

    init(store: Store) {
        self.store = store
        store.$config.receive(on: RunLoop.main).sink { [weak self] _ in self?.sync() }.store(in: &bag)
        sync()
    }

    var main: StripController? { store.mainDock.flatMap { controllers[$0.id] } }

    private func sync() {
        let want = store.config.docks.filter(\.visible).map(\.id)
        for (id, c) in controllers where !want.contains(id) {
            c.close()
            controllers[id] = nil
        }
        for id in want where controllers[id] == nil {
            let c = StripController(store: store, id: id)
            controllers[id] = c
            c.show()
        }
    }
}
