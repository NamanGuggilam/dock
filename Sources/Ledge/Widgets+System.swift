import AppKit
import AudioToolbox
import Combine
import CoreAudio
import SwiftUI

/// System and Mac-control widgets: gauges, graphs, network speed, disk, volume, quick toggles, uptime.
/// Every monitor here starts sampling only when its widget is first drawn, so a widget nobody added costs nothing.
enum SystemWidgets {
    static let defs: [WidgetDef] = [
        WidgetDef("cpuRing", "Processor ring", "System", "cpu") { _ in CPURingTile() },
        WidgetDef("memoryRing", "Memory ring", "System", "memorychip") { _ in MemoryRingTile() },
        WidgetDef("batteryRing", "Battery ring", "System", "battery.75") { _ in BatteryRingTile() },
        WidgetDef("cpuGraph", "Processor graph", "System", "chart.xyaxis.line", span: 3) { compact in
            if compact { CPURingTile() } else { CPUGraphTile() }
        },
        WidgetDef("network", "Network speed", "System", "arrow.up.arrow.down", span: 3) { compact in NetworkTile(compact: compact) },
        WidgetDef("disk", "Disk space", "System", "internaldrive") { _ in DiskTile() },
        WidgetDef("volume", "Volume", "Media", "speaker.wave.2", span: 3) { compact in VolumeTile(compact: compact) },
        WidgetDef("toggles", "Quick toggles", "System", "switch.2", span: 3.2) { compact in TogglesTile(compact: compact) },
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

/// Colour for how busy something is: accent, then orange, then red.
private func loadColor(_ v: Double) -> Color { v > 0.9 ? .red : v > 0.7 ? .orange : .accentColor }
/// Colour for a battery: green, then orange, then red as it empties.
private func batteryColor(_ v: Double) -> Color { v < 0.2 ? .red : v < 0.4 ? .orange : .green }

// ── Ring gauge ─────────────────────────────────────────────────────────────

/// A square tile with a ring that fills, a small symbol and a number (or short word) in the middle.
struct RingTile: View {
    let fraction: Double
    let color: Color
    let symbol: String
    let text: String
    let help: String

    var body: some View {
        TileBox {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.12), lineWidth: 4.5)
                Circle().trim(from: 0, to: max(0.015, SystemWidgets.clamp01(fraction)))
                    .stroke(color, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Image(systemName: symbol).font(.system(size: 8.5, weight: .semibold)).foregroundStyle(.secondary)
                    Text(text).font(.system(size: 12.5, weight: .bold, design: .rounded)).monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
                }
            }
            .padding(8)
            .aspectRatio(1, contentMode: .fit)
        }
        .help(help)
    }
}

struct CPURingTile: View {
    @ObservedObject var stats = SystemStats.shared
    var body: some View {
        RingTile(fraction: stats.cpu, color: loadColor(stats.cpu), symbol: "cpu", text: SystemWidgets.percentText(stats.cpu),
                 help: "Processor is \(SystemWidgets.percentText(stats.cpu))% busy")
    }
}

struct MemoryRingTile: View {
    @ObservedObject var stats = SystemStats.shared
    var body: some View {
        RingTile(fraction: stats.memory, color: loadColor(stats.memory), symbol: "memorychip", text: SystemWidgets.percentText(stats.memory),
                 help: "\(SystemWidgets.percentText(stats.memory))% of memory is in use")
    }
}

struct BatteryRingTile: View {
    @ObservedObject var stats = SystemStats.shared
    var body: some View {
        if let level = stats.battery {
            RingTile(fraction: level, color: batteryColor(level), symbol: stats.charging ? "bolt.fill" : "battery.75", text: SystemWidgets.percentText(level),
                     help: "Battery \(SystemWidgets.percentText(level))%" + (stats.charging ? ", charging" : ""))
        } else {
            // A desktop Mac: no battery, so show that it runs on mains power.
            RingTile(fraction: 1, color: .green, symbol: "powerplug.fill", text: "AC", help: "This Mac has no battery: it runs on mains power")
        }
    }
}

// ── Sparkline ──────────────────────────────────────────────────────────────

/// A line (or a filled area under it) through a history, oldest on the left, newest on the right. A history that
/// is not full yet starts part-way across, so the graph grows in from the right.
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
        for i in 1..<n { p.addLine(to: point(i)) }
        if filled { p.addLine(to: CGPoint(x: point(n - 1).x, y: r.maxY)); p.closeSubpath() }
        return p
    }
}

// ── Processor graph ────────────────────────────────────────────────────────

/// The last minute or two of processor load, kept from the shared sampler (one sample every 2 s).
final class CPUHistory: ObservableObject {
    static let shared = CPUHistory()
    static let length = 60
    @Published private(set) var values: [Double] = []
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
        let color = loadColor(now)
        TileBox {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("CPU").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    Text(SystemWidgets.percentText(now) + "%").font(.system(size: 18, weight: .bold, design: .rounded)).monospacedDigit()
                        .minimumScaleFactor(0.7).lineLimit(1)
                }
                ZStack {
                    SparkShape(values: history.values, ceiling: 1, limit: CPUHistory.length, filled: true)
                        .fill(LinearGradient(colors: [color.opacity(0.45), color.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                    SparkShape(values: history.values, ceiling: 1, limit: CPUHistory.length, filled: false)
                        .stroke(color, style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
        }
        .help("Processor is \(SystemWidgets.percentText(now))% busy. The graph shows about the last two minutes.")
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
    static let length = 45
    /// Bytes per second.
    @Published private(set) var down: Double = 0
    @Published private(set) var up: Double = 0
    @Published private(set) var downHistory: [Double] = []
    @Published private(set) var upHistory: [Double] = []
    private var last: [String: NetCounters] = NetworkMonitor.readCounters()
    private var lastTime = Date()
    private var timer: Timer?

    private init() {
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

    private func row(_ symbol: String, _ color: Color, _ value: Double, short: Bool) -> some View {
        HStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: short ? 8 : 9, weight: .bold)).foregroundStyle(color)
            Text(SystemWidgets.formatRate(value, short: short)).font(.system(size: short ? 12 : 12.5, weight: .semibold, design: .rounded)).monospacedDigit()
                .minimumScaleFactor(0.7).lineLimit(1)
        }
    }

    private var small: some View {
        TileBox {
            VStack(alignment: .leading, spacing: 3) {
                row("arrow.down", .accentColor, net.down, short: true)
                row("arrow.up", .orange, net.up, short: true)
            }
            .padding(.horizontal, 6)
        }
        .help(help)
    }

    private var wide: some View {
        let ceiling = SystemWidgets.graphCeiling([net.downHistory, net.upHistory], floor: 20_000)
        return TileBox {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    row("arrow.down", .accentColor, net.down, short: false)
                    row("arrow.up", .orange, net.up, short: false)
                }
                .frame(width: 82, alignment: .leading)
                ZStack {
                    SparkShape(values: net.downHistory, ceiling: ceiling, limit: NetworkMonitor.length, filled: false)
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
                    SparkShape(values: net.upHistory, ceiling: ceiling, limit: NetworkMonitor.length, filled: false)
                        .stroke(Color.orange, style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 10).padding(.vertical, 10)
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

struct DiskTile: View {
    @ObservedObject var disk = DiskMonitor.shared
    var body: some View {
        let freeText = ByteCountFormatter.string(fromByteCount: disk.free, countStyle: .file)
        let totalText = ByteCountFormatter.string(fromByteCount: disk.total, countStyle: .file)
        RingTile(fraction: disk.used, color: loadColor(disk.used), symbol: "internaldrive", text: SystemWidgets.percentText(disk.used),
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

struct VolumeTile: View {
    let compact: Bool
    @Environment(\.dockEdge) var dockEdge
    @ObservedObject var vol = VolumeMonitor.shared
    @ViewState private var open = false

    private var levelBinding: Binding<Double> { Binding(get: { vol.level }, set: { vol.set($0) }) }
    private var percent: String { vol.muted ? "Mute" : SystemWidgets.percentText(vol.level) + "%" }
    private var symbol: String { SystemWidgets.speakerSymbol(level: vol.level, muted: vol.muted) }

    private var speakerButton: some View {
        Button { vol.toggleMute() } label: {
            Image(systemName: symbol).font(.system(size: 14)).frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(vol.muted ? "Sound is muted: click to unmute" : "Click to mute")
    }

    var body: some View {
        if compact { small } else { wide }
    }

    private var wide: some View {
        TileBox {
            HStack(spacing: 8) {
                speakerButton
                Slider(value: levelBinding, in: 0...1).controlSize(.small)
                Text(SystemWidgets.percentText(vol.level) + "%").font(.system(size: 11.5, weight: .semibold, design: .rounded)).monospacedDigit()
                    .frame(width: 36, alignment: .trailing)
            }
            .padding(.horizontal, 10)
        }
        .help("Output volume \(SystemWidgets.percentText(vol.level))%")
    }

    private var small: some View {
        TileBox {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 16))
                Text(percent).font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .popTap($open)
        .help("Output volume \(SystemWidgets.percentText(vol.level))%: click to adjust")
        .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) {
            HStack(spacing: 10) {
                speakerButton
                Slider(value: levelBinding, in: 0...1).frame(width: 170)
                Text(SystemWidgets.percentText(vol.level) + "%").font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                    .frame(width: 40, alignment: .trailing)
            }
            .padding(14)
        }
    }
}

// ── Quick toggles ──────────────────────────────────────────────────────────

/// State of dark mode and Wi-Fi, and the switches for them. Dark mode is read from the global "AppleInterfaceStyle"
/// setting; Wi-Fi goes through the `networksetup` tool, run off the main thread and no more than every 10 s.
final class QuickToggles: ObservableObject {
    static let shared = QuickToggles()
    @Published private(set) var dark = false
    /// nil while unknown.
    @Published private(set) var wifi: Bool?
    @Published private(set) var hasWifi = true
    private var device: String?
    private var ticks = 0
    private var timer: Timer?

    private init() {
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.tick() }
        timer?.tolerance = 1
    }

    private func tick() {
        dark = QuickToggles.isDark()
        ticks += 1
        if ticks % 2 == 1 { refreshWifi() }
    }

    static func isDark() -> Bool { UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" }

    func toggleDark() {
        dark.toggle()  // show the change at once; checked again once the script has run
        SystemShell.run("/usr/bin/osascript", ["-e", "tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode"]) { [weak self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self?.dark = QuickToggles.isDark() }
        }
    }

    func toggleWifi() {
        guard let device, let on = wifi else { return }
        wifi = !on
        SystemShell.run("/usr/sbin/networksetup", ["-setairportpower", device, on ? "off" : "on"]) { [weak self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.refreshWifi() }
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

/// One round on / off button with a small label under it.
private struct RoundToggle: View {
    let symbol: String
    let label: String
    let on: Bool
    let help: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(on ? Color.white : Color.primary)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(on ? Color.accentColor : Color.primary.opacity(0.12)))
                Text(label).font(.system(size: 8.5, weight: .medium)).foregroundStyle(on ? Color.primary : Color.secondary).lineLimit(1)
            }
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
    }
}

/// The three switches side by side.
private struct TogglesRow: View {
    @ObservedObject var t = QuickToggles.shared
    @ObservedObject var awake = KeepAwake.shared

    var body: some View {
        HStack(spacing: 14) {
            RoundToggle(symbol: t.dark ? "moon.fill" : "moon", label: "Dark", on: t.dark,
                        help: t.dark ? "Dark mode is on: click for light mode" : "Dark mode is off: click to turn it on") { t.toggleDark() }
            RoundToggle(symbol: t.wifi == false || !t.hasWifi ? "wifi.slash" : "wifi", label: "Wi-Fi", on: t.wifi == true,
                        help: !t.hasWifi ? "This Mac has no Wi-Fi" : t.wifi == true ? "Wi-Fi is on: click to turn it off" : "Wi-Fi is off: click to turn it on",
                        enabled: t.hasWifi && t.wifi != nil) { t.toggleWifi() }
            RoundToggle(symbol: awake.on ? "cup.and.saucer.fill" : "cup.and.saucer", label: "Awake", on: awake.on,
                        help: awake.on ? "Keeping the Mac awake: click to stop" : "Keep the Mac awake") { awake.toggle() }
        }
    }
}

struct TogglesTile: View {
    let compact: Bool
    @Environment(\.dockEdge) var dockEdge
    @ObservedObject var t = QuickToggles.shared
    @ObservedObject var awake = KeepAwake.shared
    @ViewState private var open = false

    var body: some View {
        if compact {
            TileBox(active: open) {
                Image(systemName: "switch.2").font(.system(size: 18))
            }
            .popTap($open)
            .help("Quick toggles: dark mode, Wi-Fi, keep awake")
            .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) {
                TogglesRow().padding(14)
            }
        } else {
            TileBox {
                TogglesRow().padding(.horizontal, 8)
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
