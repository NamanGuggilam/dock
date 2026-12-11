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
    static let gap: CGFloat = 6
    static let margin: CGFloat = 8

    init(store: Store) {
        self.store = store
        panel = StripPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false  // the glass draws its own edge and shadow
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: StripView().environmentObject(store))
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

    /// The strip's length along its edge: what its tiles need, capped to what the screen has room for.
    static func length(content: CGFloat, available: CGFloat) -> CGFloat {
        min(max(content, 0), available - margin * 2)
    }

    private func layout() {
        guard let screen = NSScreen.main else { return }
        let c = store.config
        // With the Mac's Dock out of the way the whole screen below the menu bar is ours to sit on.
        let area = screen.visibleFrame
        let tile = c.size.points
        let thick = tile + StripController.pad * 2
        let content = c.edge.vertical ? StripMetrics.shared.content.height : StripMetrics.shared.content.width
        let long = StripController.length(content: content > 0 ? content : thick, available: c.edge.vertical ? area.height : area.width)
        let m = StripController.margin
        var frame: NSRect
        switch c.edge {
        case .left: frame = NSRect(x: area.minX + m, y: area.midY - long / 2, width: thick, height: long)
        case .right: frame = NSRect(x: area.maxX - m - thick, y: area.midY - long / 2, width: thick, height: long)
        case .top: frame = NSRect(x: area.midX - long / 2, y: area.maxY - m - thick, width: long, height: thick)
        case .bottom: frame = NSRect(x: area.midX - long / 2, y: area.minY + m, width: long, height: thick)
        }
        frame = frame.integral
        panel.level = c.aboveWindows ? .floating : NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
        panel.setFrame(frame, display: true, animate: panel.isVisible)
    }
}

/// The size the strip's tiles need, measured by the view and read by the controller to size the panel.
final class StripMetrics: ObservableObject {
    static let shared = StripMetrics()
    @Published var content: CGSize = .zero
}
