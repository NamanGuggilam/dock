import AppKit
import SwiftUI

/// Tracks whatever macOS's system "Now Playing" shows: YouTube Music in a browser, Spotify, Music, podcasts…
///
/// Apple only lets its own binaries read Now Playing, so a small JavaScript-for-Automation helper runs under
/// `/usr/bin/osascript`, polls MediaRemote once a second, and prints a JSON line whenever something changes.
/// Controls go through MediaRemote the same way, so no per-app Automation permission is needed.
final class NowPlaying: ObservableObject {
    static let shared = NowPlaying()

    /// Bundle id of the app that's playing (e.g. com.vivaldi.Vivaldi).
    @Published private(set) var sourceApp: String?
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var album = ""
    @Published private(set) var isPlaying = false
    @Published private(set) var artwork: NSImage?
    @Published private(set) var tint: Color = Color.accentColor
    @Published private(set) var duration: Double?
    /// Position at `baseDate`; nil when unknown.
    private(set) var basePosition: Double?
    private(set) var baseDate = Date()
    private var trackKey = ""
    private var sawFirstUpdate = false
    private var helper: Process?
    /// Long-running command helper; commands are written to its stdin (no per-press launch cost).
    private var commander: Process?
    private var commanderInput: FileHandle?
    /// Play state we just asked for; stale helper reports that disagree are ignored until it lands.
    private var optimistic: (playing: Bool, until: Date)?
    private var buffer = Data()
    private let artQueue = DispatchQueue(label: "ledge.nowplaying.art")

    var hasTrack: Bool { !title.isEmpty }

    var sourceIcon: NSImage? {
        guard let id = sourceApp, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    func elapsed(at date: Date = Date()) -> Double? {
        guard let basePosition else { return nil }
        let e = basePosition + (isPlaying ? date.timeIntervalSince(baseDate) : 0)
        return min(e, duration ?? e)
    }

    func start() {
        launchHelper()
        launchCommander()
    }

    // MARK: Controls (MediaRemote commands: 0 play, 1 pause, 4 next, 5 previous)

    /// Flips the UI immediately; the helper confirms within ~half a second.
    func playPause() {
        let playing = !isPlaying
        if let e = elapsed() {
            basePosition = e
            baseDate = Date()
        }
        withAnimation(.easeOut(duration: 0.15)) { isPlaying = playing }
        optimistic = (playing, Date().addingTimeInterval(2.5))
        send(playing ? 0 : 1)
    }

    func next() { send(4) }
    func previous() { send(5) }

    private func send(_ command: Int) {
        if commander?.isRunning != true { launchCommander() }
        commanderInput?.write(Data("\(command)\n".utf8))
    }

    private func launchCommander() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-l", "JavaScript", Self.commandScript]
        let input = Pipe()
        p.standardInput = input
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            commander = p
            commanderInput = input.fileHandleForWriting
        } catch {
            NSLog("NotchPad: now-playing command helper failed: \(error)")
        }
    }

    // MARK: Helper process

    private func launchHelper() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-l", "JavaScript", Self.watchScript]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            guard !chunk.isEmpty else { return }
            DispatchQueue.main.async { self?.consume(chunk) }
        }
        p.terminationHandler = { [weak self] _ in
            out.fileHandleForReading.readabilityHandler = nil
            // Keep it alive (e.g. after sleep); back off a little.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self?.launchHelper() }
        }
        do {
            try p.run()
            helper = p
        } catch {
            NSLog("NotchPad: now-playing helper failed: \(error)")
        }
    }

    private func consume(_ chunk: Data) {
        buffer.append(chunk)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<nl]
            buffer.removeSubrange(buffer.startIndex...nl)
            if let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { apply(obj) }
        }
    }

    private func apply(_ o: [String: Any]) {
        _ = sawFirstUpdate
        sawFirstUpdate = true
        let title = o["title"] as? String ?? ""
        guard !title.isEmpty else {
            clear()
            return
        }
        let artist = o["artist"] as? String ?? ""
        let app = o["app"] as? String
        var playing = o["playing"] as? Bool ?? false
        if let opt = optimistic {
            if playing == opt.playing || Date() > opt.until {
                optimistic = nil
            } else {
                playing = opt.playing // stale report from before the command landed
            }
        }
        let key = "\(app ?? "")|\(title)|\(artist)"
        let newTrack = key != trackKey

        withAnimation(.easeInOut(duration: 0.25)) {
            sourceApp = app
            self.title = title
            self.artist = artist
            album = o["album"] as? String ?? ""
            isPlaying = playing
            let d = o["duration"] as? Double ?? 0
            duration = d > 0 ? d : nil
        }

        // Snapshot elapsed + how long ago it was taken → current position.
        if let e = o["elapsed"] as? Double {
            let age = o["age"] as? Double ?? 0
            basePosition = e + (playing ? max(0, age) : 0)
            baseDate = Date()
        } else if newTrack {
            basePosition = nil
        }

        if newTrack {
            trackKey = key
            artwork = nil
            loadArtwork(title: title, artist: artist, key: key) { _ in }
        }
    }

    private func clear() {
        guard hasTrack else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            sourceApp = nil
            title = ""
            artist = ""
            isPlaying = false
            artwork = nil
        }
        trackKey = ""
    }

    // MARK: Artwork

    private func loadArtwork(title: String, artist: String, key: String, then done: @escaping (NSImage?) -> Void) {
        artQueue.async { [weak self] in
            let image = Self.catalogArtwork(title: title, artist: artist)
            let tint = image.map(Self.vividAverage) ?? Color.accentColor
            DispatchQueue.main.async {
                guard self?.trackKey == key else { return }
                withAnimation(.easeInOut(duration: 0.3)) {
                    self?.artwork = image
                    self?.tint = tint
                }
                done(image)
            }
        }
    }

    /// The search is picky about query shape, so try "title artist" then title alone (matching the artist).
    private static func catalogArtwork(title: String, artist: String) -> NSImage? {
        func search(_ term: String) -> [[String: Any]] {
            var c = URLComponents(string: "https://itunes.apple.com/search")!
            c.queryItems = [.init(name: "term", value: term), .init(name: "media", value: "music"),
                            .init(name: "entity", value: "song"), .init(name: "limit", value: "5")]
            guard let url = c.url, let data = try? Data(contentsOf: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
            return json["results"] as? [[String: Any]] ?? []
        }
        let wanted = artist.lowercased()
        let byArtist = { (r: [String: Any]) in
            let a = (r["artistName"] as? String ?? "").lowercased()
            return !wanted.isEmpty && (a.contains(wanted) || wanted.contains(a))
        }
        var results = search("\(title) \(artist)")
        if results.isEmpty { results = search(title).filter(byArtist) }
        guard let hit = results.first(where: byArtist) ?? results.first,
              let art = hit["artworkUrl100"] as? String,
              let big = URL(string: art.replacingOccurrences(of: "100x100bb", with: "300x300bb")),
              let imgData = try? Data(contentsOf: big) else { return nil }
        return NSImage(data: imgData)
    }

    /// Average colour of the cover, pushed bright enough to read on black.
    private static func vividAverage(of image: NSImage) -> Color {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return Color.accentColor }
        var px = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return Color.accentColor }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let c = NSColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.usingColorSpace(.deviceRGB)?.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        if s < 0.12 { return Color(white: 0.85) } // greyscale covers → soft white
        return Color(hue: h, saturation: min(1, max(0.45, s * 1.25)), brightness: max(0.82, b))
    }

    // MARK: Helper scripts (JavaScript for Automation, run by Apple's osascript)

    private static let watchScript: String = writeScript("nowplaying-watch.js", """
    ObjC.import('Foundation');
    function run() {
      $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework').load;
      var R = $.NSClassFromString('MRNowPlayingRequest');
      var out = $.NSFileHandle.fileHandleWithStandardOutput;
      ObjC.bindFunction('getppid', ['int', []]);
      var last = '';
      while (Number($.getppid()) !== 1) { // stop if NotchPad goes away
        var o = {};
        try {
          var item = R.localNowPlayingItem;
          var info = (item && !item.isNil()) ? item.nowPlayingInfo : null;
          if (info && !info.isNil()) {
            var g = function (k) { var v = info.objectForKey('kMRMediaRemoteNowPlayingInfo' + k); return (v && !v.isNil()) ? ObjC.unwrap(v) : null; };
            o.title = g('Title'); o.artist = g('Artist'); o.album = g('Album');
            o.duration = g('Duration'); o.elapsed = g('ElapsedTime');
            var ts = info.objectForKey('kMRMediaRemoteNowPlayingInfoTimestamp');
            o.age = (ts && !ts.isNil()) ? -ts.timeIntervalSinceNow : 0;
          }
          o.playing = R.localIsPlaying === true;
          var path = R.localNowPlayingPlayerPath;
          if (path && !path.isNil() && !path.client.isNil()) o.app = ObjC.unwrap(path.client.bundleIdentifier);
        } catch (e) { o = { error: String(e) }; }
        var key = JSON.stringify([o.title, o.artist, o.playing, o.app, o.duration, o.elapsed]);
        if (key !== last) {
          last = key;
          out.writeData($(JSON.stringify(o) + '\\n').dataUsingEncoding($.NSUTF8StringEncoding));
        }
        delay(0.5);
      }
    }
    """)

    /// Reads one command number per line from stdin and sends it. Browsers ignore MediaRemote's
    /// toggle (2), so callers send explicit play (0) / pause (1); 2 is still mapped for safety.
    private static let commandScript: String = writeScript("nowplaying-command.js", """
    ObjC.import('Foundation');
    function run() {
      $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework').load;
      ObjC.bindFunction('MRMediaRemoteSendCommand', ['bool', ['int', 'id']]);
      var R = $.NSClassFromString('MRNowPlayingRequest');
      var input = $.NSFileHandle.fileHandleWithStandardInput;
      ObjC.bindFunction('getppid', ['int', []]);
      while (Number($.getppid()) !== 1) { // stop if NotchPad goes away
        var d = input.availableData;
        if (Number(d.length) === 0) break; // EOF (JXA reports lengths as strings)
        var s = ObjC.unwrap($.NSString.alloc.initWithDataEncoding(d, $.NSUTF8StringEncoding));
        s.split('\\n').forEach(function (line) {
          var cmd = parseInt(line);
          if (isNaN(cmd)) return;
          if (cmd === 2) cmd = R.localIsPlaying === true ? 1 : 0;
          $.MRMediaRemoteSendCommand(cmd, $({}));
        });
        $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.05));
      }
    }
    """)

    private static func writeScript(_ name: String, _ source: String) -> String {
        let url = NowPlaying.supportDir.appendingPathComponent(name)
        try? source.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }
}

extension NowPlaying {
    /// Where the two small helper scripts are written.
    static let supportDir: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Ledge")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
}
