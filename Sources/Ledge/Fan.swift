import AppKit
import QuickLookThumbnailing
import SwiftUI

/// Pictures of files: the same previews Finder and the Dock show (a photo's own image, a PDF's first page), not
/// just the file-type icon.
final class Thumbs: ObservableObject {
    static let shared = Thumbs()
    @Published private(set) var images: [String: NSImage] = [:]
    private var asked = Set<String>()

    /// The preview if it is ready, else the file's icon while it is being made.
    func image(_ path: String) -> NSImage {
        if let i = images[path] { return i }
        if asked.insert(path).inserted {
            let request = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: CGSize(width: 128, height: 128), scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: [.thumbnail, .icon])
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
                guard let rep else { return }
                DispatchQueue.main.async { self.images[path] = rep.nsImage }
            }
        }
        return NSWorkspace.shared.icon(forFile: path)
    }
}

/// How a folder on the dock opens, like the Dock's stacks: a fan of its newest items curving up from the tile, each
/// with its picture and name. Click one to open it, drag it out to use it, or open the folder in Finder at the top.
final class FanPanel: NSPanel {
    override var canBecomeKey: Bool { false }
}

final class Fan {
    static let shared = Fan()
    static let limit = 9
    static let row: CGFloat = 62
    private var panel: FanPanel?
    private var monitors: [Any] = []
    private(set) var folder: URL?
    private var closedAt = Date.distantPast

    /// Open the fan for `folder` above the pointer (the tile that was clicked), or close it if it is this folder's.
    func toggle(folder: URL) {
        if panel != nil {
            let same = self.folder == folder
            close()
            if same { return }
        } else if Date().timeIntervalSince(closedAt) < 0.25, self.folder == folder {
            return  // the click that closed it must not reopen it
        }
        open(folder: folder)
    }

    private func open(folder: URL) {
        guard let screen = NSScreen.main else { return }
        let files = FolderList.contents(of: folder)
        let shown = Array(files.prefix(Fan.limit))
        let mouse = NSEvent.mouseLocation
        let size = Fan.size(count: shown.count)
        // The column of pictures stands over the tile; names run to its left; the fan leans right as it rises.
        var origin = NSPoint(x: mouse.x - Fan.pictureX - Fan.picture / 2, y: mouse.y + 30)
        origin.x = max(origin.x, screen.visibleFrame.minX + 6)
        origin.y = min(origin.y, screen.visibleFrame.maxY - size.height - 6)
        // Near the right edge of the screen there is less room to lean into: lean less, so nothing is cut off.
        let spread = Fan.spread(room: screen.visibleFrame.maxX - (mouse.x + Fan.picture / 2), count: shown.count)
        let p = FanPanel(contentRect: NSRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.contentView = FirstClickHostingView(rootView: FanView(folder: folder, files: shown, more: files.count - shown.count, close: { [weak self] in self?.close() }, spread: spread))
        p.orderFrontRegardless()
        panel = p
        self.folder = folder
        // A click anywhere else, or Esc, puts it away.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in self?.close() }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown], handler: { [weak self] e in
            if e.type == .keyDown { if e.keyCode == 53 { self?.close(); return nil } else { return e } }
            if e.window !== self?.panel { self?.close() }
            return e
        }) { monitors.append(m) }
    }

    /// Save a picture of the fan for `folder` (LEDGE_FAN_SHOT=<file>), without needing it on screen.
    func save(folder: URL, to path: String) {
        let files = Array(FolderList.contents(of: folder).prefix(Fan.limit))
        let size = Fan.size(count: files.count)
        let host = NSHostingView(rootView: FanView(folder: folder, files: files, more: 3, close: {}, still: true).frame(width: size.width, height: size.height).background(Color(white: 0.25)))
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        w.contentView = host
        host.layoutSubtreeIfNeeded()
        // Wait for the previews to be made.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }

    func close() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors = []
        panel?.orderOut(nil)
        panel = nil
        closedAt = Date()
    }

    static let picture: CGFloat = 52
    /// Wide enough for the top item at its full lean and tilt (it was cut off at 420).
    static let width: CGFloat = pictureX + picture + lean(limit) + 40
    /// Where the bottom picture's left edge is inside the panel.
    static let pictureX: CGFloat = 250

    static func size(count: Int) -> NSSize { NSSize(width: width, height: CGFloat(count + 1) * row + 16) }

    /// How much of the full lean fits in `room` points to the right of the tile (1 = all of it, 0 = straight up).
    static func spread(room: CGFloat, count: Int) -> CGFloat {
        let full = lean(count) + 30
        return full <= 0 ? 1 : min(1, max(0, (room - 10) / full))
    }

    /// How far right the item `i` rows up from the dock leans: nothing at the bottom, more with each row (a curve).
    static func lean(_ i: Int) -> CGFloat { CGFloat(i * i) * 1.6 }
}

struct FanView: View {
    let folder: URL
    let files: [String]
    let more: Int
    var close: () -> Void
    /// Drawn already open (for saving a picture of it).
    var still = false
    /// How much of the lean there is room for (see Fan.spread).
    var spread: CGFloat = 1
    @ObservedObject var thumbs = Thumbs.shared
    @ViewState private var risen = false
    private var shown: Bool { still || risen }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            // The top of the fan: the folder itself.
            row(index: files.count, name: more > 0 ? "\(more) More in Finder" : "Open in Finder", image: NSWorkspace.shared.icon(forFile: folder.path)) {
                NSWorkspace.shared.open(folder)
                close()
            }
            // Newest nearest the dock.
            ForEach(Array(files.enumerated()).reversed(), id: \.element) { i, path in
                row(index: i, name: FileManager.default.displayName(atPath: path), image: thumbs.image(path)) {
                    NSWorkspace.shared.open(URL(fileURLWithPath: path))
                    close()
                }
                .onDrag { NSItemProvider(contentsOf: URL(fileURLWithPath: path)) ?? NSItemProvider() }
                .contextMenu {
                    Button("Open") { NSWorkspace.shared.open(URL(fileURLWithPath: path)); close() }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]); close() }
                }
            }
        }
        .padding(.bottom, 8)
        .frame(width: Fan.width, alignment: .leading)
        .onAppear { withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) { risen = true } }
    }

    /// One item: its name in a pill, then its picture, leaning further right the higher it is.
    private func row(index i: Int, name: String, image: NSImage, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            // A dark pill with white text, readable over any window or wallpaper (as the Dock's own labels are).
            Text(name).font(.system(size: 12, weight: .medium)).foregroundStyle(.white).lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Color.black.opacity(0.62), in: Capsule())
                .frame(maxWidth: Fan.pictureX - 16, alignment: .trailing)
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(width: Fan.picture, height: Fan.picture)
                .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
        }
        .frame(width: Fan.pictureX + Fan.picture, height: Fan.row, alignment: .trailing)
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        // Rises out of the tile: starts stacked at the bottom, then spreads up and leans.
        .offset(x: shown ? Fan.lean(i) * spread : 0, y: shown ? 0 : CGFloat(i + 1) * Fan.row * 0.9)
        .opacity(shown ? 1 : 0)
        .rotationEffect(.degrees(shown ? Double(i) * 0.5 * Double(spread) : 0), anchor: .bottomTrailing)
    }
}

/// A folder's items as a grid of pictures (used where a fan does not fit: a dock on a side or the top edge).
struct ThumbGrid: View {
    let folder: URL
    @ObservedObject var thumbs = Thumbs.shared

    var body: some View {
        let files = FolderList.contents(of: folder)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(FileManager.default.displayName(atPath: folder.path)).font(.headline)
                Spacer()
                Button("Open in Finder") { NSWorkspace.shared.open(folder) }
            }
            if files.isEmpty { Text("This folder is empty.").font(.caption).foregroundStyle(.secondary) }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(84), spacing: 8), count: 4), spacing: 10) {
                    ForEach(files, id: \.self) { path in
                        VStack(spacing: 4) {
                            Image(nsImage: thumbs.image(path)).resizable().aspectRatio(contentMode: .fit).frame(width: 64, height: 64)
                            Text(FileManager.default.displayName(atPath: path)).font(.system(size: 10)).lineLimit(2).multilineTextAlignment(.center).frame(width: 82)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
                        .onDrag { NSItemProvider(contentsOf: URL(fileURLWithPath: path)) ?? NSItemProvider() }
                        .help(path)
                    }
                }
            }
            .frame(maxHeight: 380)
        }
        .padding(12).frame(width: 380)
    }
}
