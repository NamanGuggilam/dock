import AppKit
import AudioToolbox
import AVFoundation
import Combine
import CoreAudio
import IOKit
import SwiftUI

/// System and Mac-control widgets: gauges, graphs, network speed, disk, sound, quick toggles, uptime.
/// Every monitor here starts sampling only when its widget is first drawn, so a widget nobody added costs nothing.
enum SystemWidgets {
    static let defs: [WidgetDef] = [
        WidgetDef("cpuRing", "Processor ring", "System", "cpu") { _ in CPURingTile() },
        WidgetDef("memoryRing", "Memory ring", "System", "memorychip") { _ in MemoryRingTile() },
        WidgetDef("batteryRing", "Battery ring", "System", "bolt.circle") { _ in BatteryRingTile() },
        WidgetDef("cpuGraph", "Processor graph", "System", "chart.xyaxis.line", span: 2.4) { compact in
            if compact { CPURingTile() } else { CPUGraphTile() }
        },
        WidgetDef("network", "Network speed", "System", "arrow.up.arrow.down", span: 2.7) { compact in NetworkTile(compact: compact) },
        WidgetDef("disk", "Free disk space", "System", "internaldrive") { _ in DiskTile() },
        WidgetDef("volume", "Sound output and volume", "Media", "speaker.wave.2", span: 3.6) { compact in VolumeTile(compact: compact) },
        WidgetDef("soundOutput", "Sound output choices", "Media", "waveform") { _ in SoundButtonTile() },
        WidgetDef("micRing", "Microphone level", "Media", "mic") { _ in MicRingTile() },
        WidgetDef("toggles", "Quick toggles", "System", "switch.2", span: 4.3) { compact in TogglesTile(compact: compact) },
        WidgetDef("uptime", "Uptime", "System", "clock.arrow.circlepath") { _ in UptimeTile() },
    ]

    // ── Pure logic (checked in selfChecks) ─────────────────────────────────

    /// Bytes per second from two counter readings, given the seconds between them. Never negative.
    static func rate(bytes: UInt64, seconds: Double) -> Double {
        seconds > 0 ? Double(bytes) / seconds : 0
    }

    /// Bytes moved between two readings of every interface's counters. The counters are 32-bit and wrap around
    /// at 4 GB, so the difference is taken with wrapping arithmetic. An interface seen only once is ignored.
    static func bytesMoved(from old: [String: NetCounters], to new: [String: NetCounters]) -> (down: UInt64, up: UInt64) {
        var down: UInt64 = 0, up: UInt64 = 0
        for (name, n) in new {
            guard let o = old[name] else { continue }
            down += UInt64(n.rx &- o.rx)
            up += UInt64(n.tx &- o.tx)
        }
        return (down, up)
    }

    /// Whether an interface counts towards "network speed": real links (en0, en1, ...) and cellular. Loopback,
    /// VPN tunnels and Apple's internal links are left out so the same traffic is not counted twice.
    static func countsAsNetwork(_ name: String) -> Bool {
        name.hasPrefix("en") || name.hasPrefix("pdp_ip")
    }

    /// "1.2 MB/s", "340 KB/s", "0 B/s". Decimal units, one decimal place under 10.
    static func formatRate(_ bytesPerSecond: Double, short: Bool = false) -> String {
        let v = max(0, bytesPerSecond)
        let units: [(Double, String, String)] = [(1e9, "GB/s", "G"), (1e6, "MB/s", "M"), (1e3, "KB/s", "K")]
        for (size, long, tiny) in units where v >= size {
            let n = v / size
            let text = n < 10 ? String(format: "%.1f", n) : String(Int(n.rounded()))
            return short ? text + tiny : text + " " + long
        }
        let whole = String(Int(v.rounded()))
        return short ? whole + "B" : whole + " B/s"
    }

    /// Adds a value to a history buffer, dropping the oldest once it is longer than `limit`.
    static func pushed(_ history: [Double], _ value: Double, limit: Int) -> [Double] {
        var h = history
        h.append(value)
        if h.count > limit { h.removeFirst(h.count - limit) }
        return h
    }

    /// 0 to 1, whatever comes in.
    static func clamp01(_ v: Double) -> Double { v.isNaN ? 0 : min(1, max(0, v)) }

    /// Share of a volume that is used, from free and total bytes.
    static func usedFraction(free: Int64, total: Int64) -> Double {
        total > 0 ? clamp01(1 - Double(free) / Double(total)) : 0
    }

    /// "42" for a 0...1 value.
    static func percentText(_ fraction: Double) -> String { String(Int((clamp01(fraction) * 100).rounded())) }

    /// Height of a graph point as a share of the graph, with `ceiling` as the top.
    static func sparkLevel(_ value: Double, ceiling: Double) -> Double { ceiling > 0 ? clamp01(value / ceiling) : 0 }

    /// The scale for a network graph: at least `floor`, so a trickle does not fill the whole graph.
    static func graphCeiling(_ series: [[Double]], floor: Double) -> Double {
        max(floor, series.flatMap { $0 }.max() ?? 0)
    }

    /// "3d 4h", "5h 12m" or "12m".
    static func uptimeText(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds))
        let d = s / 86_400, h = (s % 86_400) / 3600, m = (s % 3600) / 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }

    /// "3 days, 4 hours, 12 minutes" for the tooltip.
    static func uptimeLong(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds))
        let d = s / 86_400, h = (s % 86_400) / 3600, m = (s % 3600) / 60
        func part(_ n: Int, _ w: String) -> String { "\(n) \(w)\(n == 1 ? "" : "s")" }
        var parts: [String] = []
        if d > 0 { parts.append(part(d, "day")) }
        if h > 0 { parts.append(part(h, "hour")) }
        parts.append(part(m, "minute"))
        return parts.joined(separator: ", ")
    }

    /// The speaker symbol for a volume level.
    static func speakerSymbol(level: Double, muted: Bool) -> String {
        if muted || level <= 0 { return "speaker.slash.fill" }
        return level < 0.34 ? "speaker.wave.1.fill" : level < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    /// The device name of the Wi-Fi port, from the text `networksetup -listallhardwareports` prints.
    static func wifiDevice(from listing: String) -> String? {
        var isWifi = false
        for raw in listing.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Hardware Port:") {
                let port = line.dropFirst("Hardware Port:".count).trimmingCharacters(in: .whitespaces)
                isWifi = port == "Wi-Fi" || port == "AirPort"
            } else if isWifi, line.hasPrefix("Device:") {
                let dev = line.dropFirst("Device:".count).trimmingCharacters(in: .whitespaces)
                return dev.isEmpty ? nil : dev
            }
        }
        return nil
    }

    /// On or off, from the text `networksetup -getairportpower` prints ("Wi-Fi Power (en0): On"). nil if unclear.
    static func wifiPower(from output: String) -> Bool? {
        let t = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasSuffix(": On") { return true }
        if t.hasSuffix(": Off") { return false }
        return nil
    }


    /// Whole gigabytes (decimal, as Finder shows them): "128".
    static func gigabytesText(_ bytes: Int64) -> String { String(max(0, bytes) / 1_000_000_000) }

    /// The first shortcut whose name looks like a Focus / Do Not Disturb switch.
    static func focusShortcut(in names: [String]) -> String? {
        names.first { let n = $0.lowercased(); return n.contains("do not disturb") || n.contains("focus") }
    }

    /// Whether Bluetooth is on, from `system_profiler SPBluetoothDataType` text ("State: On"). nil if unclear.
    static func bluetoothPower(from output: String) -> Bool? {
        for raw in output.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("State:") { let v = line.dropFirst(6).trimmingCharacters(in: .whitespaces); return v == "On" ? true : v == "Off" ? false : nil }
        }
        return nil
    }

    /// Checks of this group's pure logic, run by `Ledge --self-test`: (what is checked, whether it holds).
    /// None of them touches a system setting.
    static func selfChecks() -> [(String, Bool)] {
        let listing = """
        Hardware Port: Ethernet Adapter (en4)
        Device: en4
        Ethernet Address: aa:bb

        Hardware Port: Wi-Fi
        Device: en0
        Ethernet Address: cc:dd
        """
        let a: [String: NetCounters] = ["en0": NetCounters(rx: 1000, tx: 500), "en1": NetCounters(rx: 10, tx: 10)]
        let b: [String: NetCounters] = ["en0": NetCounters(rx: 3000, tx: 700), "en2": NetCounters(rx: 99, tx: 99)]
        let wrapped = bytesMoved(from: ["en0": NetCounters(rx: UInt32.max - 9, tx: 0)], to: ["en0": NetCounters(rx: 10, tx: 0)])
        return [
            ("rate: 2000 bytes in 2 s is 1000 per second", rate(bytes: 2000, seconds: 2) == 1000),
            ("rate: zero seconds gives zero, not infinity", rate(bytes: 5, seconds: 0) == 0),
            ("bytes moved: differences of shared interfaces only", bytesMoved(from: a, to: b) == (2000, 200)),
            ("bytes moved: a 32-bit counter wrap still gives a small positive number", wrapped == (20, 0)),
            ("interfaces: en0 and cellular count, loopback and tunnels do not",
             countsAsNetwork("en0") && countsAsNetwork("pdp_ip0") && !countsAsNetwork("lo0") && !countsAsNetwork("utun3") && !countsAsNetwork("awdl0")),
            ("format rate: bytes", formatRate(0) == "0 B/s" && formatRate(512) == "512 B/s"),
            ("format rate: KB/s", formatRate(1500) == "1.5 KB/s" && formatRate(340_000) == "340 KB/s"),
            ("format rate: MB/s and GB/s", formatRate(1_234_000) == "1.2 MB/s" && formatRate(25_000_000) == "25 MB/s" && formatRate(2e9) == "2.0 GB/s"),
            ("format rate: short form", formatRate(1_234_000, short: true) == "1.2M" && formatRate(40_000, short: true) == "40K" && formatRate(12, short: true) == "12B"),
            ("format rate: negative is treated as zero", formatRate(-5) == "0 B/s"),
            ("history: keeps only the newest values", pushed([1, 2, 3], 4, limit: 3) == [2, 3, 4] && pushed([], 1, limit: 3) == [1]),
            ("clamp: stays within 0 to 1", clamp01(-1) == 0 && clamp01(2) == 1 && clamp01(0.4) == 0.4 && clamp01(.nan) == 0),
            ("ring: used share of a disk", usedFraction(free: 250, total: 1000) == 0.75 && usedFraction(free: 5, total: 0) == 0),
            ("ring: percent text rounds", percentText(0.426) == "43" && percentText(1.5) == "100" && percentText(0) == "0"),
            ("graph: level is a share of the ceiling", sparkLevel(50, ceiling: 100) == 0.5 && sparkLevel(5, ceiling: 0) == 0 && sparkLevel(500, ceiling: 100) == 1),
            ("graph: ceiling never drops under the floor", graphCeiling([[1, 2], [3]], floor: 10_000) == 10_000 && graphCeiling([[50_000], [2]], floor: 10_000) == 50_000),
            ("uptime: days, hours, minutes", uptimeText(3 * 86_400 + 4 * 3600 + 5) == "3d 4h" && uptimeText(5 * 3600 + 12 * 60) == "5h 12m" && uptimeText(125) == "2m"),
            ("uptime: long form with plurals", uptimeLong(86_400 + 3600 + 60) == "1 day, 1 hour, 1 minute" && uptimeLong(2 * 3600) == "2 hours, 0 minutes"),
            ("speaker: symbol follows level and mute", speakerSymbol(level: 0.8, muted: false) == "speaker.wave.3.fill" && speakerSymbol(level: 0.5, muted: true) == "speaker.slash.fill" && speakerSymbol(level: 0.1, muted: false) == "speaker.wave.1.fill"),
            ("wi-fi: finds the device of the Wi-Fi port", wifiDevice(from: listing) == "en0" && wifiDevice(from: "Hardware Port: Thunderbolt\nDevice: en5") == nil),
            ("wi-fi: reads power state", wifiPower(from: "Wi-Fi Power (en0): On\n") == true && wifiPower(from: "Wi-Fi Power (en0): Off") == false && wifiPower(from: "Error") == nil),
            ("disk: whole gigabytes", gigabytesText(128_900_000_000) == "128" && gigabytesText(-5) == "0"),
            ("focus: finds a shortcut by name", focusShortcut(in: ["Make A Note", "Toggle Do Not Disturb"]) == "Toggle Do Not Disturb" && focusShortcut(in: ["Shazam"]) == nil),
            ("bluetooth: reads the controller state", bluetoothPower(from: "  Bluetooth Controller:\n      State: On\n") == true && bluetoothPower(from: "State: Off") == false && bluetoothPower(from: "none") == nil),
            ("mic meter: silence is 0, loud is near 1, never out of range", AudioLogic.meterLevel(db: -80) == 0 && AudioLogic.meterLevel(db: 0) == 1 && AudioLogic.meterLevel(db: -30) > 0 && AudioLogic.meterLevel(db: -30) < 0.5 && AudioLogic.meterLevel(db: .nan) == 0),
            ("recorder: timer text", AudioLogic.timerText(14) == "0:14" && AudioLogic.timerText(725) == "12:05" && AudioLogic.timerText(3723) == "1:02:03" && AudioLogic.timerText(-3) == "0:00"),
            ("recorder: file name is a dated .m4a", VoiceRecorder.fileName(Date(timeIntervalSince1970: 0)).hasPrefix("Recording 19") && VoiceRecorder.fileName(Date()).hasSuffix(".m4a")),
            ("sound: short device names", AudioLogic.shortName("MacBook Pro Speakers", transport: kAudioDeviceTransportTypeBuiltIn) == "MacBook" && AudioLogic.shortName("Naman\u{2019}s AirPods Pro", transport: kAudioDeviceTransportTypeBluetooth) == "AirPods" && AudioLogic.shortName("LG HDR 4K", transport: kAudioDeviceTransportTypeDisplayPort) == "Display" && AudioLogic.shortName("Scarlett 2i2 USB", transport: kAudioDeviceTransportTypeUSB) == "Scarlett 2i2"),
            ("sound: other devices leave the current one out", AudioLogic.others([AudioOut(id: 1, name: "a", transport: 0), AudioOut(id: 2, name: "b", transport: 0), AudioOut(id: 3, name: "c", transport: 0)], current: 1, limit: 2).map(\.id) == [2, 3]),
        ]
    }
}

// ── Helpers ────────────────────────────────────────────────────────────────

/// Runs a command off the main thread (so the dock never stalls) and hands back what it printed and its exit code.
enum SystemShell {
    static func run(_ path: String, _ args: [String], done: ((String, Int32) -> Void)? = nil) {
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = args
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            var text = "", code: Int32 = -1
            do {
                try p.run()
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                text = String(decoding: data, as: UTF8.self)
                code = p.terminationStatus
            } catch {}
            DispatchQueue.main.async { done?(text, code) }
        }
    }
}

/// Opens a pane of System Settings, e.g. "com.apple.Displays-Settings.extension".
func openSettingsPane(_ id: String) {
    if let u = URL(string: "x-apple.systempreferences:" + id) { NSWorkspace.shared.open(u) }
}

/// The colours of the widget set: soft, a little lifted from the pure system colours, as in the reference picture.
enum Hue {
    static let cpu = Color(red: 0.31, green: 0.70, blue: 0.88)
    static let memory = Color(red: 0.20, green: 0.50, blue: 0.93)
    static let green = Color(red: 0.30, green: 0.80, blue: 0.38)
    static let orange = Color(red: 0.91, green: 0.57, blue: 0.25)
    static let down = Color(red: 0.30, green: 0.72, blue: 0.86)
    static let up = Color(red: 0.42, green: 0.36, blue: 0.88)
    static let red = Color(red: 0.93, green: 0.25, blue: 0.22)
    static let blue = Color(red: 0.25, green: 0.52, blue: 0.95)
    static let purple = Color(red: 0.55, green: 0.38, blue: 0.92)
    /// Numbers and titles: white on a dark tile, a little softer than full strength.
    static let text = Color.primary.opacity(0.86)
    static let secondary = Color.primary.opacity(0.5)
}

/// Colour for a battery: green, then orange, then red as it empties.
private func batteryColor(_ v: Double) -> Color { v < 0.2 ? .red : v < 0.4 ? Hue.orange : Hue.green }

/// A round grey button with a dark symbol (the arrow buttons and the Downloads button in the reference).
struct GreyRoundIcon: View {
    let symbol: String
    var size: CGFloat
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(Color(white: 0.1))
            .frame(width: size, height: size).background(Circle().fill(Color(white: 0.72)))
    }
}

// ── Ring gauge ─────────────────────────────────────────────────────────────

/// The ring itself: a faint track and a coloured arc from the top, clockwise.
struct RingFace: View {
    let fraction: Double
    let color: Color
    let diameter: CGFloat
    var track = Color.primary.opacity(0.1)

    var body: some View {
        let w = diameter * 0.065
        ZStack {
            Circle().stroke(track, lineWidth: w)
            Circle().trim(from: 0, to: SystemWidgets.clamp01(fraction))
                .stroke(color, style: StrokeStyle(lineWidth: w, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: color.opacity(0.3), radius: diameter * 0.04)
        }
        .frame(width: diameter, height: diameter)
    }
}

/// A square tile with a ring that fills, a small symbol and a number in the middle.
struct RingTile: View {
    let fraction: Double
    let color: Color
    let symbol: String
    let text: String
    let help: String

    var body: some View {
        TileBox {
            GeometryReader { g in
                let d = min(g.size.width, g.size.height)
                ZStack {
                    RingFace(fraction: max(0.012, fraction), color: color, diameter: d * 0.76)
                    VStack(spacing: d * 0.025) {
                        Image(systemName: symbol).font(.system(size: d * 0.15, weight: .semibold)).foregroundStyle(color)
                        Text(text).font(.system(size: d * 0.2, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(Hue.text)
                            .minimumScaleFactor(0.6).lineLimit(1)
                    }
                    .frame(width: d * 0.5)
                }
                .frame(width: g.size.width, height: g.size.height)
            }
        }
        .help(help)
    }
}

struct CPURingTile: View {
    @ObservedObject var stats = SystemStats.shared
    var body: some View {
        RingTile(fraction: stats.cpu, color: Hue.cpu, symbol: "cpu", text: SystemWidgets.percentText(stats.cpu),
                 help: "Processor is \(SystemWidgets.percentText(stats.cpu))% busy")
    }
}

struct MemoryRingTile: View {
    @ObservedObject var stats = SystemStats.shared
    var body: some View {
        RingTile(fraction: stats.memory, color: Hue.memory, symbol: "memorychip", text: SystemWidgets.percentText(stats.memory),
                 help: "\(SystemWidgets.percentText(stats.memory))% of memory is in use")
    }
}

struct BatteryRingTile: View {
    @ObservedObject var stats = SystemStats.shared
    var body: some View {
        if let level = stats.battery {
            RingTile(fraction: level, color: batteryColor(level), symbol: "bolt.fill", text: SystemWidgets.percentText(level),
                     help: "Battery \(SystemWidgets.percentText(level))%" + (stats.charging ? ", charging" : ""))
        } else {
            // A desktop Mac: no battery, so show that it runs on mains power.
            RingTile(fraction: 1, color: Hue.green, symbol: "powerplug.fill", text: "AC", help: "This Mac has no battery: it runs on mains power")
        }
    }
}

// ── Sparkline ──────────────────────────────────────────────────────────────

/// A smooth line (or a filled area under it) through a history, oldest on the left, newest on the right. A history
/// that is not full yet starts part-way across, so the graph grows in from the right.
struct SparkShape: Shape {
    var values: [Double]
    var ceiling: Double
    var limit: Int
    var filled: Bool

    func path(in r: CGRect) -> Path {
        var p = Path()
        let n = values.count
        guard n > 1, limit > 1 else { return p }
        func point(_ i: Int) -> CGPoint {
            let x = r.minX + r.width * CGFloat(i + limit - n) / CGFloat(limit - 1)
            let y = r.maxY - r.height * CGFloat(SystemWidgets.sparkLevel(values[i], ceiling: ceiling))
            return CGPoint(x: x, y: y)
        }
        if filled { p.move(to: CGPoint(x: point(0).x, y: r.maxY)); p.addLine(to: point(0)) } else { p.move(to: point(0)) }
        // Curves through the midpoints between samples: smooth, and never overshooting the data.
        if n > 2 {
            for i in 1..<(n - 1) {
                let a = point(i), b = point(i + 1)
                p.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
            }
        }
        p.addLine(to: point(n - 1))
        if filled { p.addLine(to: CGPoint(x: point(n - 1).x, y: r.maxY)); p.closeSubpath() }
        return p
    }
}

/// A graph: soft fill under a line.
private struct SparkGraph: View {
    let values: [Double]
    let ceiling: Double
    let limit: Int
    let color: Color
    var line: CGFloat = 2.2
    var fillStrength = 0.3

    var body: some View {
        ZStack {
            SparkShape(values: values, ceiling: ceiling, limit: limit, filled: true)
                .fill(LinearGradient(colors: [color.opacity(fillStrength), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
            SparkShape(values: values, ceiling: ceiling, limit: limit, filled: false)
                .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
        }
    }
}

// ── Processor graph ────────────────────────────────────────────────────────

/// The last minute or two of processor load, kept from the shared sampler (one sample every 2 s).
final class CPUHistory: ObservableObject {
    static let shared = CPUHistory()
    static let length = 40
    @Published private(set) var values: [Double] = Array(repeating: 0, count: CPUHistory.length)
    private var sub: AnyCancellable?

    private init() {
        // Listen to the sampler that already runs for the other tiles, rather than sampling a second time.
        sub = SystemStats.shared.$cpu.sink { [weak self] v in
            guard let self else { return }
            self.values = SystemWidgets.pushed(self.values, v, limit: CPUHistory.length)
        }
    }
}

struct CPUGraphTile: View {
    @ObservedObject var history = CPUHistory.shared

    var body: some View {
        let now = history.values.last ?? 0
        TileBox {
            GeometryReader { g in
                let h = g.size.height
                VStack(spacing: 0) {
                    HStack(spacing: h * 0.07) {
                        Image(systemName: "cpu").font(.system(size: h * 0.13, weight: .semibold)).foregroundStyle(Hue.cpu)
                        Text("CPU").font(.system(size: h * 0.125, weight: .semibold)).foregroundStyle(Hue.secondary)
                        Spacer(minLength: 0)
                        Text(SystemWidgets.percentText(now) + "%").font(.system(size: h * 0.15, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(Hue.text)
                    }
                    .padding(.horizontal, h * 0.12).padding(.top, h * 0.1)
                    SparkGraph(values: history.values, ceiling: 1, limit: CPUHistory.length, color: Hue.cpu, line: max(1.6, h * 0.026))
                        .padding(.horizontal, h * 0.06).padding(.top, h * 0.04).padding(.bottom, h * 0.1)
                }
            }
        }
        .help("Processor is \(SystemWidgets.percentText(now))% busy. The graph shows about the last \(CPUHistory.length * 2) seconds.")
    }
}

// ── Network speed ──────────────────────────────────────────────────────────

/// One interface's running byte counters, as the system keeps them.
struct NetCounters: Equatable {
    var rx: UInt32
    var tx: UInt32
}

/// Download and upload speed, from the byte counters of the network interfaces (no permission needed, no traffic
/// is looked at, nothing is sent). Sampled every 2 s once a network widget is on the dock.
final class NetworkMonitor: ObservableObject {
    static let shared = NetworkMonitor()
    static let length = 40
    /// Bytes per second.
    @Published private(set) var down: Double = 0
    @Published private(set) var up: Double = 0
    @Published private(set) var downHistory: [Double] = []
    @Published private(set) var upHistory: [Double] = []
    private var last: [String: NetCounters] = NetworkMonitor.readCounters()
    private var lastTime = Date()
    private var timer: Timer?

    private init() {
        downHistory = Array(repeating: 0, count: NetworkMonitor.length)
        upHistory = Array(repeating: 0, count: NetworkMonitor.length)
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.sample() }
        timer?.tolerance = 0.5
    }

    private func sample() {
        let now = Date(), counters = NetworkMonitor.readCounters()
        let moved = SystemWidgets.bytesMoved(from: last, to: counters)
        let seconds = now.timeIntervalSince(lastTime)
        down = SystemWidgets.rate(bytes: moved.down, seconds: seconds)
        up = SystemWidgets.rate(bytes: moved.up, seconds: seconds)
        downHistory = SystemWidgets.pushed(downHistory, down, limit: NetworkMonitor.length)
        upHistory = SystemWidgets.pushed(upHistory, up, limit: NetworkMonitor.length)
        last = counters
        lastTime = now
    }

    /// The byte counters of every counted, running interface (getifaddrs, link-level entries).
    static func readCounters() -> [String: NetCounters] {
        var result: [String: NetCounters] = [:]
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return result }
        defer { freeifaddrs(head) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            let ifa = entry.pointee
            if let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK), let data = ifa.ifa_data {
                let flags = Int32(bitPattern: ifa.ifa_flags)
                let name = String(cString: ifa.ifa_name)
                if flags & IFF_LOOPBACK == 0, flags & IFF_UP != 0, SystemWidgets.countsAsNetwork(name) {
                    let d = data.assumingMemoryBound(to: if_data.self).pointee
                    result[name] = NetCounters(rx: d.ifi_ibytes, tx: d.ifi_obytes)
                }
            }
            cursor = ifa.ifa_next
        }
        return result
    }
}

struct NetworkTile: View {
    let compact: Bool
    @ObservedObject var net = NetworkMonitor.shared

    private var help: String { "Download \(SystemWidgets.formatRate(net.down)), upload \(SystemWidgets.formatRate(net.up))" }

    var body: some View {
        if compact { small } else { wide }
    }

    private var small: some View {
        TileBox {
            GeometryReader { g in
                let h = g.size.height
                VStack(alignment: .leading, spacing: h * 0.08) {
                    ForEach(0..<2, id: \.self) { i in
                        HStack(spacing: h * 0.03) {
                            Image(systemName: i == 0 ? "arrow.down" : "arrow.up").font(.system(size: h * 0.12, weight: .bold)).foregroundStyle(i == 0 ? Hue.down : Hue.up)
                            Text(SystemWidgets.formatRate(i == 0 ? net.down : net.up, short: true)).font(.system(size: h * 0.17, weight: .semibold, design: .rounded)).monospacedDigit()
                                .foregroundStyle(Hue.text).minimumScaleFactor(0.6).lineLimit(1)
                        }
                    }
                }
                .frame(width: g.size.width, height: g.size.height)
            }
        }
        .help(help)
    }

    private var wide: some View {
        let ceiling = SystemWidgets.graphCeiling([net.downHistory, net.upHistory], floor: 20_000)
        return TileBox {
            GeometryReader { g in
                let h = g.size.height
                VStack(spacing: 0) {
                    HStack(spacing: h * 0.03) {
                        Image(systemName: "arrow.down").font(.system(size: h * 0.12, weight: .bold)).foregroundStyle(Hue.down)
                        Text(SystemWidgets.formatRate(net.down)).font(.system(size: h * 0.135, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(Hue.text)
                        Spacer(minLength: 0)
                        Text(SystemWidgets.formatRate(net.up)).font(.system(size: h * 0.135, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(Hue.text)
                        Image(systemName: "arrow.up").font(.system(size: h * 0.12, weight: .bold)).foregroundStyle(Hue.up)
                    }
                    .minimumScaleFactor(0.7).lineLimit(1)
                    .padding(.horizontal, h * 0.1).padding(.top, h * 0.1)
                    ZStack {
                        SparkGraph(values: net.downHistory, ceiling: ceiling, limit: NetworkMonitor.length, color: Hue.down, line: max(1.6, h * 0.026), fillStrength: 0.28)
                        SparkGraph(values: net.upHistory, ceiling: ceiling, limit: NetworkMonitor.length, color: Hue.up, line: max(1.6, h * 0.026), fillStrength: 0.12)
                    }
                    .padding(.horizontal, h * 0.06).padding(.top, h * 0.04).padding(.bottom, h * 0.1)
                }
            }
        }
        .help(help)
    }
}

// ── Disk space ─────────────────────────────────────────────────────────────

/// Used and free space on the startup volume. It changes slowly, so it is read once a minute.
final class DiskMonitor: ObservableObject {
    static let shared = DiskMonitor()
    @Published private(set) var used: Double = 0
    @Published private(set) var free: Int64 = 0
    @Published private(set) var total: Int64 = 0
    private var timer: Timer?

    private init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 15
    }

    private func refresh() {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
              let f = v.volumeAvailableCapacityForImportantUsage, let t = v.volumeTotalCapacity else { return }
        free = f
        total = Int64(t)
        used = SystemWidgets.usedFraction(free: f, total: Int64(t))
    }
}

/// Free space in gigabytes, inside a ring that shows how much of the disk is used.
struct DiskTile: View {
    @ObservedObject var disk = DiskMonitor.shared
    var body: some View {
        let freeText = ByteCountFormatter.string(fromByteCount: disk.free, countStyle: .file)
        let totalText = ByteCountFormatter.string(fromByteCount: disk.total, countStyle: .file)
        RingTile(fraction: disk.used, color: Hue.orange, symbol: "internaldrive.fill", text: SystemWidgets.gigabytesText(disk.free),
                 help: "Startup disk: \(freeText) free of \(totalText) (\(SystemWidgets.percentText(disk.used))% used)")
    }
}

// ── Volume ─────────────────────────────────────────────────────────────────

/// The output volume of the default sound device, through CoreAudio. If a device does not offer a volume that way,
/// falls back to AppleScript, run off the main thread.
final class VolumeMonitor: ObservableObject {
    static let shared = VolumeMonitor()
    /// 0 to 1.
    @Published private(set) var level: Double = 0.5
    @Published private(set) var hardwareMuted = false
    private var savedLevel: Double = 0.5
    private var timer: Timer?
    private var fallbackWork: DispatchWorkItem?

    var muted: Bool { hardwareMuted || level <= 0 }

    private init() {
        refresh()
        // The volume can be changed by the keyboard or another app, so look again every couple of seconds.
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 0.5
    }

    func refresh() {
        if let v = VolumeMonitor.readVolume() { level = Double(v) }
        hardwareMuted = VolumeMonitor.readMute() ?? false
    }

    func set(_ value: Double) {
        let v = SystemWidgets.clamp01(value)
        level = v
        if v > 0 { savedLevel = v }
        if VolumeMonitor.writeVolume(Float(v)) { return }
        // No CoreAudio volume on this device: ask AppleScript, but not for every step of a slider drag.
        fallbackWork?.cancel()
        let work = DispatchWorkItem {
            SystemShell.run("/usr/bin/osascript", ["-e", "set volume output volume \(Int((v * 100).rounded()))"])
        }
        fallbackWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    /// Mute or unmute. Devices with a real mute switch use it; otherwise mute is "volume 0, remembered".
    func toggleMute() {
        if let m = VolumeMonitor.readMute(), VolumeMonitor.writeMute(!m) {
            hardwareMuted = !m
        } else if level > 0 {
            savedLevel = level
            set(0)
        } else {
            set(savedLevel > 0 ? savedLevel : 0.5)
        }
    }

    // CoreAudio plumbing.
    private static func outputDevice() -> AudioObjectID? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device)
        return status == noErr && device != AudioObjectID(kAudioObjectUnknown) ? device : nil
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    }

    /// 'vmvc': the "virtual main volume", the same one the volume keys move.
    private static let volumeSelector = AudioObjectPropertySelector(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)

    private static func readVolume() -> Float32? {
        guard let dev = outputDevice() else { return nil }
        var addr = address(volumeSelector)
        guard AudioObjectHasProperty(dev, &addr) else { return nil }
        var v = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &v) == noErr ? v : nil
    }

    private static func writeVolume(_ value: Float32) -> Bool {
        guard let dev = outputDevice() else { return false }
        var addr = address(volumeSelector)
        var settable = DarwinBoolean(false)
        guard AudioObjectHasProperty(dev, &addr), AudioObjectIsPropertySettable(dev, &addr, &settable) == noErr, settable.boolValue else { return false }
        var v = value
        return AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr
    }

    private static func readMute() -> Bool? {
        guard let dev = outputDevice() else { return nil }
        var addr = address(kAudioDevicePropertyMute)
        guard AudioObjectHasProperty(dev, &addr) else { return nil }
        var m = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &m) == noErr ? m != 0 : nil
    }

    private static func writeMute(_ mute: Bool) -> Bool {
        guard let dev = outputDevice() else { return false }
        var addr = address(kAudioDevicePropertyMute)
        var settable = DarwinBoolean(false)
        guard AudioObjectHasProperty(dev, &addr), AudioObjectIsPropertySettable(dev, &addr, &settable) == noErr, settable.boolValue else { return false }
        var m: UInt32 = mute ? 1 : 0
        return AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m) == noErr
    }
}

/// A fat slider: a light bar that fills from the left, with a white knob.
private struct VolumeSlider: View {
    @Binding var value: Double

    var body: some View {
        GeometryReader { g in
            let h = g.size.height, w = g.size.width
            let x = h / 2 + (w - h) * CGFloat(SystemWidgets.clamp01(value))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.16)).frame(height: h * 0.78)
                Capsule().fill(Color.primary.opacity(0.62)).frame(width: x, height: h * 0.78)
                Circle().fill(Color.white).shadow(color: .black.opacity(0.35), radius: 1.5, y: 0.5).frame(width: h, height: h).offset(x: x - h)
            }
            .frame(width: w, height: h)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in value = SystemWidgets.clamp01(Double((v.location.x - h / 2) / max(1, w - h))) })
        }
    }
}

/// Volume and the list of sound outputs: the body of the popovers.
private struct OutputPanel: View {
    @ObservedObject var vol = VolumeMonitor.shared
    @ObservedObject var outputs = AudioOutputs.shared
    var close: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button { vol.toggleMute() } label: {
                    Image(systemName: SystemWidgets.speakerSymbol(level: vol.level, muted: vol.muted)).font(.system(size: 14)).frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(vol.muted ? "Sound is muted: click to unmute" : "Click to mute")
                VolumeSlider(value: Binding(get: { vol.level }, set: { vol.set($0) })).frame(width: 150, height: 16)
                Text(SystemWidgets.percentText(vol.level) + "%").font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit().frame(width: 40, alignment: .trailing)
            }
            Divider()
            Text("Output").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            ForEach(outputs.devices) { d in
                Button { outputs.select(d); close() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: d.symbol).frame(width: 20)
                        Text(d.name).lineLimit(1)
                        Spacer(minLength: 8)
                        if d.id == outputs.current { Image(systemName: "checkmark").foregroundStyle(Hue.blue) }
                    }
                    .font(.system(size: 12.5)).padding(.vertical, 5).padding(.horizontal, 8).contentShape(Rectangle())
                    .background(Color.primary.opacity(d.id == outputs.current ? 0.1 : 0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain).help("Play sound through \(d.name)")
            }
        }
        .padding(14).frame(width: 270)
    }
}

/// The waveform button: opens the sound output choices.
struct SoundButtonTile: View {
    @Environment(\.dockEdge) var dockEdge
    @ViewState private var open = false

    var body: some View {
        TileBox(active: open) {
            GeometryReader { g in
                Image(systemName: "waveform").font(.system(size: min(g.size.width, g.size.height) * 0.3, weight: .semibold)).foregroundStyle(Hue.text)
                    .frame(width: g.size.width, height: g.size.height)
            }
        }
        .popTap($open)
        .help("Sound output: choose where sound plays")
        .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) { OutputPanel(close: { open = false }) }
    }
}

struct VolumeTile: View {
    let compact: Bool
    @Environment(\.dockEdge) var dockEdge
    @ObservedObject var vol = VolumeMonitor.shared
    @ObservedObject var outputs = AudioOutputs.shared
    @ViewState private var open = false

    private var levelBinding: Binding<Double> { Binding(get: { vol.level }, set: { vol.set($0) }) }
    private var symbol: String { SystemWidgets.speakerSymbol(level: vol.level, muted: vol.muted) }
    private var percent: String { vol.muted ? "Mute" : SystemWidgets.percentText(vol.level) + "%" }

    var body: some View {
        if compact { small } else { wide }
    }

    private var small: some View {
        TileBox(active: open) {
            GeometryReader { g in
                let h = g.size.height
                VStack(spacing: h * 0.03) {
                    Image(systemName: symbol).font(.system(size: h * 0.26)).foregroundStyle(Hue.text)
                    Text(percent).font(.system(size: h * 0.15, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(Hue.secondary)
                }
                .frame(width: g.size.width, height: g.size.height)
            }
        }
        .popTap($open)
        .help("Output volume \(SystemWidgets.percentText(vol.level))%: click to adjust or change the output")
        .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) { OutputPanel(close: { open = false }) }
    }

    private var wide: some View {
        let current = outputs.currentDevice
        let others = AudioLogic.others(outputs.devices, current: outputs.current, limit: 2)
        return TileBox {
            GeometryReader { g in
                let h = g.size.height
                HStack(spacing: h * 0.05) {
                    VStack(alignment: .leading, spacing: h * 0.1) {
                        HStack(spacing: h * 0.06) {
                            Image(systemName: current?.symbol ?? "laptopcomputer").font(.system(size: h * 0.12)).foregroundStyle(Hue.secondary)
                            Text(current?.short ?? "Sound").font(.system(size: h * 0.115, weight: .bold)).foregroundStyle(Hue.text).lineLimit(1)
                        }
                        HStack(spacing: h * 0.05) {
                            Button { vol.toggleMute() } label: {
                                Image(systemName: symbol).font(.system(size: h * 0.12)).foregroundStyle(Hue.text).frame(width: h * 0.15)
                            }
                            .buttonStyle(.plain).help(vol.muted ? "Sound is muted: click to unmute" : "Click to mute")
                            VolumeSlider(value: levelBinding).frame(height: h * 0.15)
                            Text(SystemWidgets.percentText(vol.level) + "%").font(.system(size: h * 0.095, weight: .semibold, design: .rounded)).monospacedDigit()
                                .foregroundStyle(Hue.secondary).frame(width: h * 0.24, alignment: .trailing)
                        }
                    }
                    .padding(.horizontal, h * 0.1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: h * 0.11, style: .continuous).fill(Color.primary.opacity(0.05)))
                    ForEach(others) { d in
                        Button { outputs.select(d) } label: {
                            VStack(spacing: h * 0.05) {
                                Image(systemName: d.symbol).font(.system(size: h * 0.2)).foregroundStyle(Hue.secondary)
                                Text(d.short).font(.system(size: h * 0.095, weight: .semibold)).foregroundStyle(Hue.secondary).lineLimit(1).minimumScaleFactor(0.7)
                            }
                            .frame(width: h * 0.62).frame(maxHeight: .infinity)
                            .background(RoundedRectangle(cornerRadius: h * 0.11, style: .continuous).fill(Color.primary.opacity(0.05)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).help("Play sound through \(d.name)")
                    }
                }
                .padding(h * 0.08)
            }
        }
        .help("Output: \(current?.name ?? "unknown"), volume \(SystemWidgets.percentText(vol.level))%")
    }
}

// ── Microphone ring ────────────────────────────────────────────────────────

/// A green ring around a microphone, filling with the live input level. Click to start or stop listening; the
/// microphone is not touched (and no permission asked) until then.
struct MicRingTile: View {
    @ObservedObject var mic = MicMonitor.shared

    var body: some View {
        TileBox(active: false) {
            GeometryReader { g in
                let d = min(g.size.width, g.size.height)
                ZStack {
                    RingFace(fraction: mic.listening ? max(0.02, mic.level) : 0, color: Hue.green, diameter: d * 0.76,
                             track: mic.listening ? Color.primary.opacity(0.1) : Hue.green.opacity(0.28))
                    Image(systemName: "mic.fill").font(.system(size: d * 0.2, weight: .semibold)).foregroundStyle(mic.listening ? Hue.green : Hue.green.opacity(0.7))
                }
                .frame(width: g.size.width, height: g.size.height)
                .animation(.easeOut(duration: 0.08), value: mic.level)
            }
        }
        .onTapGesture { mic.toggle() }
        .help(mic.listening ? "Listening to the microphone: click to stop" : "Microphone level: click to start (macOS asks for access the first time)")
    }
}

// ── Quick toggles ──────────────────────────────────────────────────────────

/// State of Wi-Fi, Bluetooth and Focus, and the switches for them. Everything runs off the main thread and
/// nothing is asked of the user until a button is clicked.
///   Wi-Fi:      real switch, `networksetup -setairportpower`; state from `-getairportpower`.
///   Bluetooth:  real switch if the `blueutil` tool is installed; otherwise opens the Bluetooth pane. State from system_profiler.
///   Focus:      runs a Shortcuts shortcut named like "Do Not Disturb" / "Focus" if you have one; otherwise opens the Focus pane.
///   Brightness: steps with the `brightness` tool if installed; otherwise opens the Displays pane (no public API).
///   Keyboard backlight: opens the Keyboard pane (no public API).
final class QuickToggles: ObservableObject {
    static let shared = QuickToggles()
    /// nil while unknown.
    @Published private(set) var wifi: Bool?
    @Published private(set) var bluetooth: Bool?
    @Published private(set) var focus = false
    @Published private(set) var hasWifi = true
    private var device: String?
    private var focusShortcut: String?
    private var ticks = 0
    private var timer: Timer?

    private init() {
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.tick() }
        timer?.tolerance = 1
        SystemShell.run("/usr/bin/shortcuts", ["list"]) { [weak self] text, _ in
            self?.focusShortcut = SystemWidgets.focusShortcut(in: text.split(separator: "\n").map(String.init))
        }
    }

    private func tick() {
        ticks += 1
        if ticks % 2 == 1 { refreshWifi() }
        if ticks % 3 == 1 { refreshBluetooth() }
    }

    private static func tool(_ name: String) -> String? {
        ["/opt/homebrew/bin/", "/usr/local/bin/"].map { $0 + name }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func toggleWifi() {
        guard let device, let on = wifi else { return }
        wifi = !on
        SystemShell.run("/usr/sbin/networksetup", ["-setairportpower", device, on ? "off" : "on"]) { [weak self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.refreshWifi() }
        }
    }

    func toggleBluetooth() {
        guard let tool = QuickToggles.tool("blueutil"), let on = bluetooth else { openSettingsPane("com.apple.BluetoothSettings"); return }
        bluetooth = !on
        SystemShell.run(tool, ["--power", on ? "0" : "1"]) { [weak self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.refreshBluetooth() }
        }
    }

    func toggleFocus() {
        guard let name = focusShortcut else { openSettingsPane("com.apple.Focus-Settings.extension"); return }
        focus.toggle()
        SystemShell.run("/usr/bin/shortcuts", ["run", name])
    }

    func stepBrightness() {
        guard let tool = QuickToggles.tool("brightness") else { openSettingsPane("com.apple.Displays-Settings.extension"); return }
        SystemShell.run(tool, ["-l"]) { text, _ in
            // The tool prints "display 0: brightness 0.500000".
            let words = text.split(whereSeparator: { $0 == " " || $0 == "\n" })
            guard let at = words.firstIndex(of: "brightness"), at + 1 < words.count, let v = Double(words[at + 1]) else {
                openSettingsPane("com.apple.Displays-Settings.extension"); return
            }
            let next = v >= 0.95 ? 0.25 : min(1, (v * 4).rounded(.down) / 4 + 0.25)
            SystemShell.run(tool, [String(format: "%.2f", next)])
        }
    }

    func openKeyboard() { openSettingsPane("com.apple.Keyboard-Settings.extension") }

    var focusIsReal: Bool { focusShortcut != nil }

    private func refreshBluetooth() {
        SystemShell.run("/usr/sbin/system_profiler", ["SPBluetoothDataType"]) { [weak self] text, _ in
            if let on = SystemWidgets.bluetoothPower(from: text) { self?.bluetooth = on }
        }
    }

    private func refreshWifi() {
        guard let device else {
            SystemShell.run("/usr/sbin/networksetup", ["-listallhardwareports"]) { [weak self] text, _ in
                guard let self else { return }
                if let d = SystemWidgets.wifiDevice(from: text) {
                    self.device = d
                    self.hasWifi = true
                    self.refreshWifi()
                } else {
                    self.hasWifi = false
                    self.wifi = nil
                }
            }
            return
        }
        SystemShell.run("/usr/sbin/networksetup", ["-getairportpower", device]) { [weak self] text, _ in
            if let on = SystemWidgets.wifiPower(from: text) { self?.wifi = on }
        }
    }
}

/// The Bluetooth rune (SF Symbols has no public one), drawn as a line.
private struct BluetoothMark: Shape {
    func path(in r: CGRect) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + r.width * x, y: r.minY + r.height * y) }
        var p = Path()
        p.move(to: pt(0.05, 0.28)); p.addLine(to: pt(0.95, 0.74)); p.addLine(to: pt(0.5, 1)); p.addLine(to: pt(0.5, 0))
        p.addLine(to: pt(0.95, 0.26)); p.addLine(to: pt(0.05, 0.72))
        return p
    }
}

/// One round button: a symbol in a circle, with a coloured ring when it is on.
private struct RoundToggle: View {
    let symbol: String
    let tint: Color
    let on: Bool
    let help: String
    let size: CGFloat
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if symbol == "bluetooth" {
                    BluetoothMark().stroke(style: StrokeStyle(lineWidth: size * 0.05, lineCap: .round, lineJoin: .round)).frame(width: size * 0.22, height: size * 0.38)
                } else {
                    Image(systemName: symbol).font(.system(size: size * 0.36, weight: .medium))
                }
            }
                .foregroundStyle(on ? tint : Color.primary.opacity(0.62))
                .frame(width: size, height: size)
                .background(Circle().fill(on ? tint.opacity(0.14) : Color.primary.opacity(0.07)))
                .overlay(Circle().strokeBorder(tint, lineWidth: on ? max(1.5, size * 0.045) : 0))
                .contentShape(Circle())
                .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
    }
}

/// The five buttons side by side: Wi-Fi, Bluetooth, brightness, Focus, keyboard backlight.
private struct TogglesRow: View {
    let size: CGFloat
    @ObservedObject var t = QuickToggles.shared

    var body: some View {
        HStack(spacing: size * 0.2) {
            RoundToggle(symbol: t.wifi == false ? "wifi.slash" : "wifi", tint: Hue.blue, on: t.wifi == true,
                        help: !t.hasWifi ? "This Mac has no Wi-Fi" : t.wifi == true ? "Wi-Fi is on: click to turn it off" : "Wi-Fi is off: click to turn it on",
                        size: size, enabled: t.hasWifi && t.wifi != nil) { t.toggleWifi() }
            RoundToggle(symbol: "bluetooth", tint: Hue.blue, on: t.bluetooth == true,
                        help: t.bluetooth == true ? "Bluetooth is on: click to turn it off (or open Bluetooth settings)" : "Bluetooth is off: click to turn it on (or open Bluetooth settings)",
                        size: size) { t.toggleBluetooth() }
            RoundToggle(symbol: "sun.max", tint: Hue.blue, on: false, help: "Brightness: click to step it up (opens Display settings if this Mac cannot be controlled)", size: size) { t.stepBrightness() }
            RoundToggle(symbol: "moon.zzz.fill", tint: Hue.orange, on: t.focus,
                        help: t.focusIsReal ? (t.focus ? "Focus is on: click to turn it off" : "Click to turn on Focus") : "Focus: opens Focus settings",
                        size: size) { t.toggleFocus() }
            RoundToggle(symbol: "keyboard", tint: Hue.blue, on: false, help: "Keyboard backlight: opens Keyboard settings", size: size) { t.openKeyboard() }
        }
    }
}

struct TogglesTile: View {
    let compact: Bool
    @Environment(\.dockEdge) var dockEdge
    @ViewState private var open = false

    var body: some View {
        if compact {
            TileBox(active: open) {
                GeometryReader { g in
                    Image(systemName: "switch.2").font(.system(size: min(g.size.width, g.size.height) * 0.3)).foregroundStyle(Hue.text)
                        .frame(width: g.size.width, height: g.size.height)
                }
            }
            .popTap($open)
            .help("Quick toggles: Wi-Fi, Bluetooth, brightness, Focus, keyboard")
            .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) {
                TogglesRow(size: 44).padding(14)
            }
        } else {
            TileBox {
                GeometryReader { g in
                    TogglesRow(size: g.size.height * 0.64).frame(width: g.size.width, height: g.size.height)
                }
            }
        }
    }
}

// ── Uptime ─────────────────────────────────────────────────────────────────

struct UptimeTile: View {
    @ObservedObject var clock = Clock.shared  // ticks so the number stays current
    var body: some View {
        let up = ProcessInfo.processInfo.systemUptime
        _ = clock.now
        return TileBox {
            VStack(spacing: 1) {
                Image(systemName: "power").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                Text(SystemWidgets.uptimeText(up)).font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                    .minimumScaleFactor(0.7).lineLimit(1)
                Text("up").font(.system(size: 9.5, weight: .medium)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 3)
        }
        .help("This Mac has been up for \(SystemWidgets.uptimeLong(up))")
    }
}
