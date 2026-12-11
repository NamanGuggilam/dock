import AppKit
import Combine
import IOKit.ps
import IOKit.pwr_mgt

// ── Clock ──────────────────────────────────────────────────────────────────
final class Clock: ObservableObject {
    static let shared = Clock()
    @Published var now = Date()
    private var timer: Timer?
    private init() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.now = Date() }
        timer?.tolerance = 0.2
    }
}

// ── System: processor, memory, battery ─────────────────────────────────────
final class SystemStats: ObservableObject {
    static let shared = SystemStats()
    /// 0 to 1.
    @Published var cpu: Double = 0
    @Published var memory: Double = 0
    /// nil on a Mac without a battery.
    @Published var battery: Double?
    @Published var charging = false
    private var last: (busy: UInt64, total: UInt64)?
    private var timer: Timer?

    private init() {
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.sample() }
        timer?.tolerance = 0.5
    }

    private func sample() {
        if let t = SystemStats.cpuTicks() {
            if let l = last, t.total > l.total { cpu = Double(t.busy - l.busy) / Double(t.total - l.total) }
            last = t
        }
        memory = SystemStats.memoryUsed() ?? memory
        let b = SystemStats.batteryState()
        battery = b?.level
        charging = b?.charging ?? false
    }

    static func cpuTicks() -> (busy: UInt64, total: UInt64)? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) } }
        guard kr == KERN_SUCCESS else { return nil }
        let user = UInt64(info.cpu_ticks.0), system = UInt64(info.cpu_ticks.1), idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        return (user + system + nice, user + system + nice + idle)
    }

    /// Share of memory in use: active, wired and compressed pages.
    static func memoryUsed() -> Double? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) } }
        guard kr == KERN_SUCCESS else { return nil }
        let used = UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        let total = ProcessInfo.processInfo.physicalMemory
        return total > 0 ? min(1, Double(used) * Double(vm_kernel_page_size) / Double(total)) : nil
    }

    static func batteryState() -> (level: Double, charging: Bool)? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for src in list {
            guard let d = IOPSGetPowerSourceDescription(blob, src)?.takeUnretainedValue() as? [String: Any], let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return (Double(cur) / Double(max), (d[kIOPSIsChargingKey] as? Bool) ?? false)
        }
        return nil
    }
}

// ── Keep awake ─────────────────────────────────────────────────────────────
final class KeepAwake: ObservableObject {
    static let shared = KeepAwake()
    @Published private(set) var on = false
    private var assertion: IOPMAssertionID = 0

    func toggle() {
        if on {
            IOPMAssertionRelease(assertion)
            on = false
        } else {
            on = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Ledge: keep awake" as CFString, &assertion) == kIOReturnSuccess
        }
    }
}

// ── Clipboard history (kept in memory only; gone when Ledge quits) ─────────
final class ClipboardHistory: ObservableObject {
    static let shared = ClipboardHistory()
    static let limit = 25
    @Published private(set) var items: [String] = []
    private var change = NSPasteboard.general.changeCount
    private var timer: Timer?

    private init() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in self?.poll() }
        timer?.tolerance = 0.3
    }

    private func poll() {
        let pb = NSPasteboard.general
        guard pb.changeCount != change else { return }
        change = pb.changeCount
        // Password managers mark what they copy: never keep that.
        let types = pb.types?.map(\.rawValue) ?? []
        if types.contains("org.nspasteboard.ConcealedType") || types.contains("org.nspasteboard.TransientType") { return }
        guard let s = pb.string(forType: .string), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        items = ClipboardHistory.adding(s, to: items)
    }

    /// Newest first, no repeats, at most `limit`.
    static func adding(_ s: String, to items: [String]) -> [String] {
        Array(([s] + items.filter { $0 != s }).prefix(limit))
    }

    func copy(_ s: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(s, forType: .string)
        change = pb.changeCount
        items = ClipboardHistory.adding(s, to: items)
    }

    func clear() { items = [] }
}

// ── Focus timer ────────────────────────────────────────────────────────────
final class Pomodoro: ObservableObject {
    static let shared = Pomodoro()
    enum Phase { case focus, rest }
    @Published private(set) var phase: Phase = .focus
    @Published private(set) var remaining: Int
    @Published private(set) var running = false
    private var timer: Timer?
    private let store = Store.shared

    private init() { remaining = Store.shared.config.focusMinutes * 60 }

    var total: Int { (phase == .focus ? store.config.focusMinutes : store.config.breakMinutes) * 60 }
    var progress: Double { total > 0 ? 1 - Double(remaining) / Double(total) : 0 }

    func toggle() {
        running.toggle()
        timer?.invalidate()
        guard running else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
    }

    func reset() {
        timer?.invalidate()
        running = false
        phase = .focus
        remaining = total
    }

    /// End the current stretch now and start the other one.
    func skip() {
        phase = phase == .focus ? .rest : .focus
        remaining = total
    }

    func setFocus(minutes: Int) {
        store.config.focusMinutes = minutes
        if phase == .focus && !running { remaining = total }
    }

    private func tick() {
        remaining -= 1
        guard remaining <= 0 else { return }
        NSSound(named: "Glass")?.play()
        skip()
    }
}

// ── Weather (Open-Meteo: no account; only the city you typed and its coordinates are sent) ──
final class Weather: ObservableObject {
    static let shared = Weather()
    @Published private(set) var temperature: Double?
    @Published private(set) var high: Double?
    @Published private(set) var low: Double?
    @Published private(set) var code: Int?
    @Published private(set) var place: String = ""
    @Published private(set) var error: String?
    private var timer: Timer?
    private let store = Store.shared
    private let metric = Locale.current.measurementSystem != .us

    var unit: String { metric ? "°C" : "°F" }

    private init() {
        place = store.config.city
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 20 * 60, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 60
    }

    /// Look the city up, remember where it is, and fetch its weather.
    func setCity(_ name: String) {
        let city = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !city.isEmpty else {
            store.config.city = ""
            store.config.latitude = nil
            store.config.longitude = nil
            temperature = nil
            place = ""
            return
        }
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        c.queryItems = [URLQueryItem(name: "name", value: city), URLQueryItem(name: "count", value: "1")]
        fetch(c.url!) { [weak self] (r: GeoResult?) in
            guard let self else { return }
            guard let hit = r?.results?.first else { return self.error = "Could not find \u{201C}\(city)\u{201D}" }
            self.store.config.city = hit.name
            self.store.config.latitude = hit.latitude
            self.store.config.longitude = hit.longitude
            self.place = hit.name
            self.refresh()
        }
    }

    func refresh() {
        guard let lat = store.config.latitude, let lon = store.config.longitude else { return }
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.3f", lat)),
            URLQueryItem(name: "longitude", value: String(format: "%.3f", lon)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code"),
            URLQueryItem(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
            URLQueryItem(name: "forecast_days", value: "1"),
            URLQueryItem(name: "temperature_unit", value: metric ? "celsius" : "fahrenheit"),
            URLQueryItem(name: "timezone", value: "auto"),
        ]
        fetch(c.url!) { [weak self] (r: Forecast?) in
            guard let self else { return }
            guard let r else { return self.error = "Weather is not reachable" }
            self.error = nil
            self.temperature = r.current.temperature_2m
            self.code = r.current.weather_code
            self.high = r.daily.temperature_2m_max.first
            self.low = r.daily.temperature_2m_min.first
        }
    }

    private func fetch<T: Decodable>(_ url: URL, _ done: @escaping (T?) -> Void) {
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Ledge", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, _, _ in
            let value = data.flatMap { try? JSONDecoder().decode(T.self, from: $0) }
            DispatchQueue.main.async { done(value) }
        }.resume()
    }

    private struct GeoResult: Decodable {
        struct Hit: Decodable { let name: String; let latitude: Double; let longitude: Double }
        let results: [Hit]?
    }
    private struct Forecast: Decodable {
        struct Current: Decodable { let temperature_2m: Double; let weather_code: Int }
        struct Daily: Decodable { let temperature_2m_max: [Double]; let temperature_2m_min: [Double] }
        let current: Current
        let daily: Daily
    }

    /// SF Symbol and a word for a WMO weather code.
    static func look(_ code: Int?) -> (symbol: String, word: String) {
        switch code {
        case .some(0): return ("sun.max", "Clear")
        case .some(1), .some(2): return ("cloud.sun", "Partly cloudy")
        case .some(3): return ("cloud", "Cloudy")
        case .some(45), .some(48): return ("cloud.fog", "Fog")
        case .some(51...57): return ("cloud.drizzle", "Drizzle")
        case .some(61...67), .some(80...82): return ("cloud.rain", "Rain")
        case .some(71...77), .some(85...86): return ("cloud.snow", "Snow")
        case .some(95...99): return ("cloud.bolt.rain", "Thunderstorm")
        default: return ("cloud.sun", "Weather")
        }
    }
}

// ── The apps that are running (the ones the Dock would show) ───────────────
final class RunningApps: ObservableObject {
    static let shared = RunningApps()
    /// Bundle paths of running apps that have a Dock presence, in launch order.
    @Published private(set) var paths: [String] = []
    @Published private(set) var frontmost: String?
    private var bag = Set<AnyCancellable>()

    private init() {
        refresh()
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didActivateApplicationNotification] {
            nc.publisher(for: name).sink { [weak self] _ in self?.refresh() }.store(in: &bag)
        }
    }

    private func refresh() {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        paths = apps.compactMap { $0.bundleURL?.path }
        frontmost = NSWorkspace.shared.frontmostApplication?.bundleURL?.path
    }

    static func instance(at path: String) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.bundleURL?.path == path && $0.activationPolicy == .regular }
    }

    /// Running apps that are not pinned: shown after the pinned ones, as the Dock does.
    static func extras(running: [String], pinned: [String]) -> [String] {
        var seen = Set(pinned)
        return running.filter { seen.insert($0).inserted }
    }
}
