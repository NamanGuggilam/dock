import AppKit
import SwiftUI

/// One kind of widget in the catalogue. A dock item of kind `.widget` names one by `id`.
struct WidgetDef: Identifiable {
    let id: String
    let name: String
    /// The section of the catalogue it is listed under.
    let category: String
    /// SF Symbol shown in the catalogue.
    let symbol: String
    /// How many tiles wide it is on a horizontal dock (1 = a square tile). On a vertical dock every widget is one
    /// tile and is asked for its compact form.
    var span: CGFloat = 1
    /// Builds the view. `compact` is true on a vertical dock: draw a square version.
    let make: (_ compact: Bool) -> AnyView

    init<V: View>(_ id: String, _ name: String, _ category: String, _ symbol: String, span: CGFloat = 1, @ViewBuilder make: @escaping (_ compact: Bool) -> V) {
        self.id = id
        self.name = name
        self.category = category
        self.symbol = symbol
        self.span = span
        self.make = { AnyView(make($0)) }
    }
}

/// The catalogue: every widget a dock can hold. Each group lives in its own file and adds its widgets here.
enum WidgetRegistry {
    static let all: [WidgetDef] = CoreWidgets.defs + TimeWidgets.defs + SystemWidgets.defs + UtilityWidgets.defs + ProductivityWidgets.defs + InfoWidgets.defs + DataWidgets.defs + PlanWidgets.defs
    static let byID: [String: WidgetDef] = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    static let categories = ["Apps & Files", "Time", "Weather", "Media", "System", "Productivity", "People", "Markets", "Business", "Developer", "Utilities", "Ledge"]
}

/// The widgets Ledge started with, plus the flip clock and the song tile.
enum CoreWidgets {
    static let defs: [WidgetDef] = [
        WidgetDef("apps", "Apps (favourites and most used)", "Apps & Files", "square.grid.2x2.fill") { _ in AppsFolderTile(glyph: false) },
        WidgetDef("open", "Open apps", "Apps & Files", "macwindow.on.rectangle") { _ in OpenTile() },
        WidgetDef("minimized", "Minimised windows", "Apps & Files", "arrow.down.right.and.arrow.up.left.rectangle") { _ in MinimizedTile() },
        WidgetDef("shelf", "File shelf", "Apps & Files", "tray") { _ in ShelfTile() },
        WidgetDef("trash", "Trash", "Apps & Files", "trash") { _ in TrashTile() },
        WidgetDef("clock", "Clock", "Time", "clock", span: 1.7) { compact in PlainClockTile(compact: compact) },
        WidgetDef("flipClock", "Flip clock", "Time", "clock.badge", span: 2.5) { compact in FlipClockTile(compact: compact) },
        WidgetDef("weather", "Weather", "Weather", "cloud.sun", span: 1.5) { compact in WeatherChipTile(compact: compact) },
        WidgetDef("today", "Time, date and weather", "Time", "clock.badge.checkmark", span: 2) { compact in TodayTile(compact: compact) },
        WidgetDef("nowPlaying", "Now playing", "Media", "music.note", span: 4.2) { compact in NowPlayingTile(compact: compact) },
        WidgetDef("system", "System bars", "System", "cpu") { _ in SystemTile() },
        WidgetDef("awake", "Keep awake", "System", "cup.and.saucer") { _ in AwakeTile() },
        WidgetDef("clipboard", "Clipboard", "Utilities", "doc.on.clipboard") { _ in ClipboardTile() },
        WidgetDef("calculator", "Calculator", "Utilities", "plus.forwardslash.minus") { _ in CalculatorTile() },
        WidgetDef("zen", "Zen", "Ledge", "leaf") { _ in ZenTile() },
        WidgetDef("research", "Research (answers from Claude)", "Ledge", "sparkles") { _ in ResearchTile() },
        WidgetDef("brief", "Morning brief", "Ledge", "sun.max") { _ in BriefTile() },
        WidgetDef("settings", "Dock Manager button", "Ledge", "gearshape") { _ in SettingsTile() },
    ]
}

/// A flip clock: each digit on its own split card.
struct FlipClockTile: View {
    let compact: Bool
    @ObservedObject var clock = Clock.shared

    /// The four digits to show: hours and minutes, in the 12- or 24-hour form this Mac uses.
    static func digits(_ date: Date, twentyFour: Bool, calendar: Calendar = .current) -> [Int] {
        var h = calendar.component(.hour, from: date)
        let m = calendar.component(.minute, from: date)
        if !twentyFour { h = h % 12 == 0 ? 12 : h % 12 }
        return [h / 10, h % 10, m / 10, m % 10]
    }

    static var usesTwentyFour: Bool { !(DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "").contains("a") }

    var body: some View {
        let d = FlipClockTile.digits(clock.now, twentyFour: FlipClockTile.usesTwentyFour)
        GeometryReader { g in
            if compact {
                VStack(spacing: 3) {
                    HStack(spacing: 2) { card(d[0], g.size.height * 0.36); card(d[1], g.size.height * 0.36) }
                    HStack(spacing: 2) { card(d[2], g.size.height * 0.36); card(d[3], g.size.height * 0.36) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 4) {
                    card(d[0], g.size.height * 0.62); card(d[1], g.size.height * 0.62)
                    Spacer().frame(width: 3)
                    card(d[2], g.size.height * 0.62); card(d[3], g.size.height * 0.62)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .help(clock.now.formatted(date: .complete, time: .shortened))
    }

    /// One digit card: a rounded slab with the line across its middle where it would flip.
    private func card(_ digit: Int, _ size: CGFloat) -> some View {
        Text("\(digit)").font(.system(size: size, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.opacity(0.42), in: RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            .overlay(Rectangle().fill(Color.black.opacity(0.35)).frame(height: 1.5))
    }
}

/// What is playing anywhere on the Mac: artwork, title, artist, how far in, and previous / play / next.
struct NowPlayingTile: View {
    let compact: Bool
    @ObservedObject var music = NowPlaying.shared
    @ObservedObject var clock = Clock.shared  // ticks the progress bar

    var body: some View {
        if compact { small } else { wide }
    }

    private var art: some View {
        Group {
            if let image = music.artwork {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.primary.opacity(0.1)
                    Image(systemName: "music.note").font(.system(size: 18)).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// One tile: the artwork; click plays or pauses.
    private var small: some View {
        TileBox {
            art.clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous)).padding(5)
                .overlay { if music.hasTrack && !music.isPlaying { Image(systemName: "play.fill").font(.system(size: 15)).foregroundStyle(.white).shadow(radius: 3) } }
        }
        .onTapGesture { music.playPause() }
        .help(music.hasTrack ? "\(music.title)\(music.artist.isEmpty ? "" : " · " + music.artist)" : "Nothing is playing")
    }

    private var wide: some View {
        TileBox {
            Scaled { u in
                HStack(spacing: 14 * u) {
                    art.frame(width: 84 * u, height: 84 * u).clipShape(RoundedRectangle(cornerRadius: 14 * u, style: .continuous))
                    VStack(alignment: .leading, spacing: 1 * u) {
                        Text(music.hasTrack ? music.title : "Nothing playing").font(.system(size: RefStyle.size(19, u), weight: .semibold)).lineLimit(1)
                        Text(music.hasTrack ? music.artist : "Play something").font(RefStyle.caption(16, u)).foregroundStyle(.secondary).lineLimit(1)
                        GeometryReader { g in
                            let f = NowPlayingTile.fraction(elapsed: music.elapsed(at: clock.now), duration: music.duration)
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.18))
                                Capsule().fill(Color.primary.opacity(0.8)).frame(width: max(6 * u, g.size.width * f))
                            }
                        }
                        .frame(height: 6 * u).padding(.top, 6 * u)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 8 * u) {
                        RoundButton(symbol: "backward.fill", diameter: 34 * u, glyph: 14 * u, fill: Color.primary.opacity(0.2), enabled: music.hasTrack) { music.previous() }
                        RoundButton(symbol: music.isPlaying ? "pause.fill" : "play.fill", diameter: 48 * u, glyph: 20 * u, fill: Color.primary.opacity(0.2), enabled: music.hasTrack) { music.playPause() }
                        RoundButton(symbol: "forward.fill", diameter: 34 * u, glyph: 14 * u, fill: Color.primary.opacity(0.2), enabled: music.hasTrack) { music.next() }
                    }
                }
                .padding(.horizontal, 10 * u)
            }
        }
    }

    /// How far through the track, 0 to 1 (0 when unknown).
    static func fraction(elapsed: Double?, duration: Double?) -> CGFloat {
        guard let elapsed, let duration, duration > 0 else { return 0 }
        return CGFloat(min(1, max(0, elapsed / duration)))
    }
}

/// The plain clock: just large rounded numerals.
struct PlainClockTile: View {
    let compact: Bool
    @ObservedObject var clock = Clock.shared

    var body: some View {
        TileBox {
            Scaled { u in
                // Just the digits: the AM / PM mark is left out.
                Text(clock.now.formatted(.dateTime.hour().minute()).replacingOccurrences(of: "\\s*[AaPp]\\.?[Mm]\\.?", with: "", options: .regularExpression))
                    .font(.system(size: compact ? 22 : RefStyle.size(46, u), weight: .semibold, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .help(clock.now.formatted(date: .complete, time: .shortened))
    }
}

/// The compact weather tile: the weather symbol and the temperature on one line (stacked on a side dock).
struct WeatherChipTile: View {
    let compact: Bool
    @Environment(\.dockEdge) var dockEdge
    @ObservedObject var weather = Weather.shared
    @ViewState private var open = false
    @ViewState private var city = ""

    var body: some View {
        let look = Weather.look(weather.code)
        let temp = weather.temperature.map { "\(Int($0.rounded()))°" }
        TileBox(active: open) {
            Scaled { u in
                let icon = Image(systemName: weather.temperature == nil ? "location.slash" : look.symbol).symbolRenderingMode(.multicolor)
                if compact {
                    VStack(spacing: 2) {
                        icon.font(.system(size: 18))
                        Text(temp ?? "Set city").font(.system(size: temp == nil ? 9 : 13, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(spacing: 8 * u) {
                        icon.font(.system(size: RefStyle.size(36, u)))
                        Text(temp ?? "Set city").font(.system(size: RefStyle.size(temp == nil ? 20 : 40, u), weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .popTap($open) { city = weather.place }
        .help(weather.temperature == nil ? "Weather: click to set your city" : "\(look.word) in \(weather.place)")
        .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) { WeatherPanel(city: $city) }
    }
}
