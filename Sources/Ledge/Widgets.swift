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
        WidgetDef("apps", "Apps (favourites and most used)", "Apps & Files", "square.grid.2x2.fill") { _ in AppsTile() },
        WidgetDef("open", "Open apps", "Apps & Files", "macwindow.on.rectangle") { _ in OpenTile() },
        WidgetDef("minimized", "Minimised windows", "Apps & Files", "arrow.down.right.and.arrow.up.left.rectangle") { _ in MinimizedTile() },
        WidgetDef("shelf", "File shelf", "Apps & Files", "tray") { _ in ShelfTile() },
        WidgetDef("trash", "Trash", "Apps & Files", "trash") { _ in TrashTile() },
        WidgetDef("clock", "Clock", "Time", "clock") { _ in ClockTile() },
        WidgetDef("flipClock", "Flip clock", "Time", "clock.badge", span: 2.5) { compact in FlipClockTile(compact: compact) },
        WidgetDef("weather", "Weather", "Weather", "cloud.sun") { _ in WeatherTile() },
        WidgetDef("today", "Time, date and weather", "Time", "clock.badge.checkmark", span: 2) { compact in TodayTile(compact: compact) },
        WidgetDef("nowPlaying", "Now playing", "Media", "music.note", span: 4.4) { compact in NowPlayingTile(compact: compact) },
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
            HStack(spacing: 10) {
                art.aspectRatio(1, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous)).padding(.vertical, 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(music.hasTrack ? music.title : "Nothing playing").font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    Text(music.hasTrack ? music.artist : "Play something and it shows here").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.15))
                            Capsule().fill(Color.primary.opacity(0.7)).frame(width: max(3, g.size.width * NowPlayingTile.fraction(elapsed: music.elapsed(at: clock.now), duration: music.duration)))
                        }
                    }
                    .frame(height: 4).padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    control("backward.fill", 11) { music.previous() }
                    control(music.isPlaying ? "pause.fill" : "play.fill", 15) { music.playPause() }
                    control("forward.fill", 11) { music.next() }
                }
            }
            .padding(.horizontal, 8)
        }
    }

    private func control(_ symbol: String, _ size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size)).frame(width: size * 2.1, height: size * 2.1).background(Color.primary.opacity(0.12), in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain).disabled(!music.hasTrack)
    }

    /// How far through the track, 0 to 1 (0 when unknown).
    static func fraction(elapsed: Double?, duration: Double?) -> CGFloat {
        guard let elapsed, let duration, duration > 0 else { return 0 }
        return CGFloat(min(1, max(0, elapsed / duration)))
    }
}
