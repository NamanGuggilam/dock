import AppKit
import Combine
import IOKit.ps
import IOKit.pwr_mgt
import ApplicationServices
import AVFoundation
import CoreAudio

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

// ── Weather (Open-Meteo: no account; only the city you typed and its coordinates are sent) ──
final class Weather: ObservableObject {
    static let shared = Weather()
    @Published private(set) var temperature: Double?
    @Published private(set) var high: Double?
    @Published private(set) var low: Double?
    @Published private(set) var code: Int?
    /// The next few days (today first), for the forecast widget. Empty until the first answer arrives.
    @Published private(set) var daily: [Day] = []
    /// Wind now: speed in `windUnit`, the direction it blows FROM in degrees (0 = north), and gusts.
    @Published private(set) var windSpeed: Double?
    @Published private(set) var windDirection: Double?
    @Published private(set) var windGusts: Double?
    @Published private(set) var place: String = ""
    @Published private(set) var error: String?
    private var timer: Timer?
    private let store = Store.shared
    private let metric = Locale.current.measurementSystem != .us

    var unit: String { metric ? "°C" : "°F" }
    /// Wind speed unit follows the Mac's measurement system, like the temperature.
    var windUnit: String { metric ? "km/h" : "mph" }

    /// One forecast day: the date as Open-Meteo gives it ("2026-06-14"), its weather code and high / low.
    struct Day: Equatable {
        let date: String
        let code: Int?
        let high: Double?
        let low: Double?
    }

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
            daily = []
            windSpeed = nil
            windDirection = nil
            windGusts = nil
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
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,wind_speed_10m,wind_direction_10m,wind_gusts_10m"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min"),
            URLQueryItem(name: "forecast_days", value: "4"),
            URLQueryItem(name: "wind_speed_unit", value: metric ? "kmh" : "mph"),
            URLQueryItem(name: "temperature_unit", value: metric ? "celsius" : "fahrenheit"),
            URLQueryItem(name: "timezone", value: "auto"),
        ]
        fetch(c.url!) { [weak self] (r: Forecast?) in
            guard let self else { return }
            guard let r else { return self.error = "Weather is not reachable" }
            self.error = nil
            self.temperature = r.current.temperature_2m
            self.code = r.current.weather_code
            self.high = r.daily?.temperature_2m_max?.first ?? nil
            self.low = r.daily?.temperature_2m_min?.first ?? nil
            self.windSpeed = r.current.wind_speed_10m
            self.windDirection = r.current.wind_direction_10m
            self.windGusts = r.current.wind_gusts_10m
            self.daily = Weather.days(r.daily)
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
        // Everything but the temperature and code is optional so an answer with fields missing still decodes.
        struct Current: Decodable {
            let temperature_2m: Double
            let weather_code: Int
            let wind_speed_10m: Double?
            let wind_direction_10m: Double?
            let wind_gusts_10m: Double?
        }
        let current: Current
        let daily: Daily?
    }
    fileprivate struct Daily: Decodable {
        let time: [String]?
        let weather_code: [Int?]?
        let temperature_2m_max: [Double?]?
        let temperature_2m_min: [Double?]?
    }

    /// Lines the daily arrays up into days (a missing array or a missing entry just leaves that field empty).
    fileprivate static func days(_ d: Daily?) -> [Day] {
        guard let d, let times = d.time else { return [] }
        func at<T>(_ a: [T?]?, _ i: Int) -> T? { a.flatMap { i < $0.count ? $0[i] : nil } }
        return times.enumerated().map { i, t in Day(date: t, code: at(d.weather_code, i), high: at(d.temperature_2m_max, i), low: at(d.temperature_2m_min, i)) }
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
    /// Apps that have been asked to open and are not up yet (what the Dock shows by bouncing the icon).
    @Published private(set) var launching: Set<String> = []
    private var bag = Set<AnyCancellable>()

    private init() {
        refresh()
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didActivateApplicationNotification] {
            nc.publisher(for: name).sink { [weak self] _ in self?.refresh() }.store(in: &bag)
        }
        nc.publisher(for: NSWorkspace.willLaunchApplicationNotification).sink { [weak self] note in
            guard let self, let path = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleURL?.path else { return }
            self.launching.insert(path)
            // An app that never finishes launching must not pulse for ever.
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.launching.remove(path) }
        }.store(in: &bag)
        nc.publisher(for: NSWorkspace.didLaunchApplicationNotification).sink { [weak self] note in
            if let path = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleURL?.path { self?.launching.remove(path) }
        }.store(in: &bag)
    }

    private func refresh() {
        let front = NSWorkspace.shared.frontmostApplication?.bundleURL?.path
        if let front, front != frontmost { Usage.shared.used(front) }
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

// ── Which apps you use most (counted each time an app comes to the front; kept on this Mac only) ──
final class Usage: ObservableObject {
    static let shared = Usage()
    private static let key = "usage"
    @Published private(set) var counts: [String: Int]
    private var pending: DispatchWorkItem?

    private init() { counts = (UserDefaults.standard.dictionary(forKey: Usage.key) as? [String: Int]) ?? [:] }

    func used(_ path: String) {
        // System helpers (the login window, and the like) are not apps you chose to use.
        guard path.hasSuffix(".app"), path != Bundle.main.bundlePath, !path.hasPrefix("/System/Library/") || path.hasSuffix("/Finder.app") else { return }
        counts[path, default: 0] += 1
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in UserDefaults.standard.set(self?.counts, forKey: Usage.key) }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    /// The most used apps that still exist and are not in `excluding`, most used first.
    static func mostUsed(_ counts: [String: Int], excluding: [String], limit: Int, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [String] {
        let skip = Set(excluding)
        return counts.filter { !skip.contains($0.key) && exists($0.key) }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(limit).map(\.key)
    }
}

// ── Badges (the red counts on Dock icons) ──────────────────────────────────
/// macOS shows an app's badge only on its own Dock. With Accessibility permission Ledge can read those labels from
/// the (hidden) Dock and show them on its own icons. Off until you turn it on in Settings.
final class Badges: ObservableObject {
    static let shared = Badges()
    /// App bundle path to badge text ("3", "•").
    @Published private(set) var labels: [String: String] = [:]
    private var timer: Timer?

    var trusted: Bool { AXIsProcessTrusted() }

    /// Ask macOS for the permission (it shows its own prompt and opens System Settings).
    func askPermission() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    func set(on: Bool) {
        timer?.invalidate()
        timer = nil
        guard on else { return labels = [:] }
        read()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.read() }
        timer?.tolerance = 1
    }

    private func read() {
        guard trusted, let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return labels = [:] }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        var found: [String: String] = [:]
        for list in Badges.children(of: app) {
            for item in Badges.children(of: list) {
                var label: CFTypeRef?
                var url: CFTypeRef?
                guard AXUIElementCopyAttributeValue(item, "AXStatusLabel" as CFString, &label) == .success, let text = label as? String, !text.isEmpty,
                      AXUIElementCopyAttributeValue(item, kAXURLAttribute as CFString, &url) == .success, let u = url as? URL else { continue }
                found[u.path.hasSuffix("/") ? String(u.path.dropLast()) : u.path] = text
            }
        }
        if found != labels { labels = found }
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }
}

// ── Sound: output devices, microphone level, voice recorder ────────────────
// Nothing here touches the microphone until the user clicks a widget that needs it.

/// The testable parts of the sound widgets.
enum AudioLogic {
    /// 0 to 1 from a meter reading in decibels (-60 and quieter is 0, 0 dB is 1). Gamma 1.6 keeps quiet rooms from looking busy.
    static func meterLevel(db: Float) -> Double {
        if db.isNaN { return 0 }
        let linear = min(1, max(0, Double(db + 60) / 60))
        return pow(linear, 1.6)
    }

    /// "0:14", "12:05", "1:02:03".
    static func timerText(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// A short label for an output device: "MacBook", "AirPods", "Display", else the first word or two.
    static func shortName(_ name: String, transport: UInt32) -> String {
        let n = name.trimmingCharacters(in: .whitespaces)
        for word in ["MacBook", "AirPods", "Mac mini", "Mac Studio", "iMac", "Studio Display", "HomePod", "Beats"] where n.localizedCaseInsensitiveContains(word) {
            return word == "Studio Display" ? "Display" : word
        }
        if transport == kAudioDeviceTransportTypeHDMI || transport == kAudioDeviceTransportTypeDisplayPort { return "Display" }
        let words = n.split(separator: " ")
        if words.count <= 2 { return n.isEmpty ? "Sound" : n }
        return words.prefix(2).joined(separator: " ")
    }

    /// The SF Symbol for an output device.
    static func symbol(name: String, transport: UInt32) -> String {
        let n = name.lowercased()
        if n.contains("airpods") { return "airpodspro" }
        if n.contains("homepod") { return "homepodmini.fill" }
        if n.contains("macbook") || n.contains("built-in") || n.contains("speakers") && transport == kAudioDeviceTransportTypeBuiltIn { return "laptopcomputer" }
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeUSB: return "hifispeaker"
        case kAudioDeviceTransportTypeBuiltIn: return "laptopcomputer"
        default: return "speaker.wave.2"
        }
    }

    /// The other devices, current one left out, at most `limit`.
    static func others(_ all: [AudioOut], current: AudioObjectID, limit: Int) -> [AudioOut] {
        Array(all.filter { $0.id != current }.prefix(limit))
    }
}

struct AudioOut: Identifiable, Equatable {
    let id: AudioObjectID
    let name: String
    let transport: UInt32
    var short: String { AudioLogic.shortName(name, transport: transport) }
    var symbol: String { AudioLogic.symbol(name: name, transport: transport) }
}

/// The Mac's sound output devices (CoreAudio) and which one is the default. Looks again every 3 s, so a pair of
/// AirPods that connects shows up without any action.
final class AudioOutputs: ObservableObject {
    static let shared = AudioOutputs()
    @Published private(set) var devices: [AudioOut] = []
    @Published private(set) var current: AudioObjectID = 0
    private var timer: Timer?

    private init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 1
    }

    var currentDevice: AudioOut? { devices.first { $0.id == current } }

    func refresh() {
        let list = AudioOutputs.readDevices()
        if list != devices { devices = list }
        let cur = AudioOutputs.readDefault()
        if cur != current { current = cur }
    }

    /// Make `device` the default output. Done in CoreAudio, no permission needed.
    func select(_ device: AudioOut) {
        var id = device.id
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &id)
        if status == noErr { current = device.id }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.refresh(); VolumeMonitor.shared.refresh() }
    }

    private static func readDefault() -> AudioObjectID {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        _ = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device)
        return device
    }

    private static func readDevices() -> [AudioOut] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        var out: [AudioOut] = []
        for id in ids {
            // Only devices that have output streams.
            var streams = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
            var sz: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &sz) == noErr, sz > 0 else { continue }
            var transport: UInt32 = 0
            var tAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var tSize = UInt32(MemoryLayout<UInt32>.size)
            _ = AudioObjectGetPropertyData(id, &tAddr, 0, nil, &tSize, &transport)
            // Hidden helper devices (aggregates made by apps) are not choices a person wants.
            if transport == kAudioDeviceTransportTypeAggregate || transport == kAudioDeviceTransportTypeVirtual { continue }
            var nAddr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var cf: Unmanaged<CFString>?
            var nSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(id, &nAddr, 0, nil, &nSize, &cf) == noErr, let name = cf?.takeRetainedValue() as String? else { continue }
            out.append(AudioOut(id: id, name: name, transport: transport))
        }
        return out
    }
}

/// Microphone permission, asked only when a widget is clicked. The system kills an app that asks without a usage
/// text in its Info.plist, so without one Ledge opens the Microphone pane of System Settings instead of asking.
enum MicAccess {
    static var hasUsageText: Bool { Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil }
    static var authorized: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    /// Call from a click only.
    static func request(_ done: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: done(true)
        case .notDetermined where hasUsageText:
            AVCaptureDevice.requestAccess(for: .audio) { granted in DispatchQueue.main.async { done(granted) } }
        default:
            if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") { NSWorkspace.shared.open(u) }
            done(false)
        }
    }

    /// An AVAudioRecorder with metering on, writing to `url`; nil if the microphone cannot be opened.
    static func recorder(url: URL, settings: [String: Any]) -> AVAudioRecorder? {
        guard let r = try? AVAudioRecorder(url: url, settings: settings) else { return nil }
        r.isMeteringEnabled = true
        return r.prepareToRecord() && r.record() ? r : nil
    }
}

/// The live input level, while the user has switched it on. Nothing is kept: the sound goes to a temporary file
/// that is deleted when the meter stops.
final class MicMonitor: ObservableObject {
    static let shared = MicMonitor()
    @Published private(set) var level: Double = 0
    @Published private(set) var listening = false
    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var file: URL?

    func toggle() {
        if listening { stop(); return }
        MicAccess.request { [weak self] ok in if ok { self?.begin() } }
    }

    private func begin() {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ledge-meter-\(UUID().uuidString).caf")
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16]
        guard let r = MicAccess.recorder(url: url, settings: settings) else { return }
        recorder = r
        file = url
        listening = true
        timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            guard let self, let r = self.recorder else { return }
            r.updateMeters()
            self.level = AudioLogic.meterLevel(db: r.averagePower(forChannel: 0))
        }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        recorder?.stop(); recorder = nil
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
        listening = false
        level = 0
    }
}

/// Records the microphone to ~/Documents/Recordings as .m4a (AAC). Asks for the microphone on the first click.
final class VoiceRecorder: ObservableObject {
    static let shared = VoiceRecorder()
    static let bars = 26
    enum State { case idle, recording, paused }
    @Published private(set) var state: State = .idle
    @Published private(set) var elapsed: TimeInterval = 0
    /// Newest level last, 0 to 1.
    @Published private(set) var levels: [Double] = []
    @Published private(set) var lastFile: URL?
    private var recorder: AVAudioRecorder?
    private var timer: Timer?

    static var folder: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Recordings", isDirectory: true) }

    static func fileName(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Recording " + f.string(from: date) + ".m4a"
    }

    /// Start (idle), or stop and save (recording or paused).
    func startOrStop() {
        if state == .idle { MicAccess.request { [weak self] ok in if ok { self?.begin() } } } else { stop() }
    }

    func pauseOrResume() {
        guard let r = recorder else { return }
        if state == .recording { r.pause(); state = .paused } else if state == .paused { r.record(); state = .recording }
    }

    private func begin() {
        try? FileManager.default.createDirectory(at: VoiceRecorder.folder, withIntermediateDirectories: true)
        let url = VoiceRecorder.folder.appendingPathComponent(VoiceRecorder.fileName(Date()))
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96000]
        guard let r = MicAccess.recorder(url: url, settings: settings) else { return }
        recorder = r
        lastFile = url
        elapsed = 0
        levels = []
        state = .recording
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self, let r = self.recorder else { return }
            self.elapsed = r.currentTime
            if self.state == .recording {
                r.updateMeters()
                self.levels = SystemWidgets.pushed(self.levels, AudioLogic.meterLevel(db: r.averagePower(forChannel: 0)), limit: VoiceRecorder.bars)
            }
        }
    }

    private func stop() {
        timer?.invalidate(); timer = nil
        recorder?.stop(); recorder = nil
        state = .idle
        elapsed = 0
        levels = []
    }

    func showFolder() {
        try? FileManager.default.createDirectory(at: VoiceRecorder.folder, withIntermediateDirectories: true)
        if let f = lastFile, FileManager.default.fileExists(atPath: f.path) { NSWorkspace.shared.activateFileViewerSelecting([f]) } else { NSWorkspace.shared.open(VoiceRecorder.folder) }
    }
}
