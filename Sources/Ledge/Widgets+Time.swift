import AppKit
import Combine
import SwiftUI

/// Time and weather widgets.
enum TimeWidgets {
    static let defs: [WidgetDef] = [
        WidgetDef("secondsClock", "Clock with seconds", "Time", "clock.fill", span: 2.2) { compact in SecondsClockTile(compact: compact) },
        WidgetDef("analogClock", "Analog clock", "Time", "clock.circle") { _ in AnalogClockTile() },
        WidgetDef("date", "Date", "Time", "calendar") { _ in DateTile() },
        WidgetDef("weekStrip", "Week", "Time", "calendar.day.timeline.left", span: 3.8) { compact in WeekStripTile(compact: compact) },
        WidgetDef("dayProgress", "Day progress", "Time", "sun.max.circle", span: 1.9) { compact in ProgressTile(kind: .day, compact: compact) },
        WidgetDef("monthProgress", "Month progress", "Time", "calendar.circle", span: 1.9) { compact in ProgressTile(kind: .month, compact: compact) },
        WidgetDef("yearProgress", "Year progress", "Time", "circle.dotted", span: 1.9) { compact in ProgressTile(kind: .year, compact: compact) },
        WidgetDef("stopwatch", "Stopwatch", "Time", "stopwatch", span: 2.6) { compact in StopwatchTile(compact: compact) },
        WidgetDef("sun", "Sunrise and sunset", "Time", "sunrise", span: 3.6) { compact in SunTile(compact: compact) },
        WidgetDef("weatherWide", "Weather with forecast", "Weather", "cloud.sun.fill", span: 3.2) { compact in WeatherWideTile(compact: compact) },
        WidgetDef("wind", "Wind", "Weather", "wind", span: 3.1) { compact in WindTile(compact: compact) },
        WidgetDef("hourly", "Hourly forecast", "Weather", "clock.arrow.circlepath", span: 4.3) { compact in HourlyTile(compact: compact) },
        WidgetDef("condition", "Conditions", "Weather", "cloud.rain.fill", span: 1.5) { compact in ConditionTile(compact: compact) },
        WidgetDef("forecast4", "Four-day forecast", "Weather", "calendar.badge.clock", span: 3) { compact in Forecast4Tile(compact: compact) },
        WidgetDef("weatherPlace", "Weather at a place", "Weather", "location.fill", span: 3.5) { compact in PlaceWeatherTile(compact: compact) },
    ]

    // MARK: Pure logic

    /// The pieces of a clock reading: hour, minute, second as text, plus AM / PM ("" in the 24-hour form).
    /// The 24-hour form pads the hour ("07"); the 12-hour form does not ("7").
    static func clockParts(_ date: Date, twentyFour: Bool, calendar: Calendar = .current) -> (hour: String, minute: String, second: String, suffix: String) {
        let h = calendar.component(.hour, from: date)
        let m = calendar.component(.minute, from: date)
        let s = calendar.component(.second, from: date)
        let two = { (n: Int) in String(format: "%02d", n) }
        if twentyFour { return (two(h), two(m), two(s), "") }
        return ("\(h % 12 == 0 ? 12 : h % 12)", two(m), two(s), h < 12 ? "AM" : "PM")
    }

    /// Angles in degrees clockwise from 12 o'clock for the three hands (the hour hand creeps with the minutes).
    static func handAngles(_ date: Date, calendar: Calendar = .current) -> (hour: Double, minute: Double, second: Double) {
        let h = Double(calendar.component(.hour, from: date) % 12)
        let m = Double(calendar.component(.minute, from: date))
        let s = Double(calendar.component(.second, from: date))
        return ((h + m / 60) * 30, (m + s / 60) * 6, s * 6)
    }

    /// The seven days of the week that contains `date`, starting on the calendar's first weekday.
    static func weekDays(containing date: Date, calendar: Calendar = .current) -> [Date] {
        guard let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start else { return [date] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    enum Span { case day, month, year }

    /// How much of the day, month or year has passed, 0 to 1 (by the clock, so it moves smoothly).
    static func progress(_ span: Span, at date: Date, calendar: Calendar = .current) -> Double {
        let unit: Calendar.Component = span == .day ? .day : span == .month ? .month : .year
        guard let interval = calendar.dateInterval(of: unit, for: date), interval.duration > 0 else { return 0 }
        return min(1, max(0, date.timeIntervalSince(interval.start) / interval.duration))
    }

    /// How many dots the progress grid has: hours in a day, days in this month, weeks in a year.
    static func dotCount(_ span: Span, at date: Date, calendar: Calendar = .current) -> Int {
        switch span {
        case .day: return 24
        case .month: return calendar.range(of: .day, in: .month, for: date)?.count ?? 30
        case .year: return 52
        }
    }

    /// The text for a stopwatch reading: "03:07.4", or "1:03:07" once past an hour (tenths are dropped there to fit).
    static func stopwatchText(_ elapsed: TimeInterval) -> String {
        let total = max(0, elapsed)
        let tenths = Int(total * 10) % 10
        let secs = Int(total)
        let h = secs / 3600, m = (secs / 60) % 60, s = secs % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d.%d", m, s, tenths)
    }

    /// Sunrise and sunset on the local day of `date` at a place, by the standard sunrise equation
    /// (mean solar noon, solar anomaly, equation of the centre, declination, hour angle). Good to a couple of minutes.
    /// nil when the sun does not rise or set that day (polar day or night). `longitude` is positive east.
    static func sunTimes(on date: Date, latitude: Double, longitude: Double, calendar: Calendar = .current) -> (rise: Date, set: Date)? {
        let rad = Double.pi / 180
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
        let julian = noon.timeIntervalSince1970 / 86400 + 2440587.5
        let n = (julian - 2451545.0 + 0.0008).rounded()
        let jStar = n - longitude / 360
        let m = (357.5291 + 0.98560028 * jStar).truncatingRemainder(dividingBy: 360)
        let c = 1.9148 * sin(m * rad) + 0.02 * sin(2 * m * rad) + 0.0003 * sin(3 * m * rad)
        let lambda = (m + c + 180 + 102.9372).truncatingRemainder(dividingBy: 360)
        let transit = 2451545.0 + jStar + 0.0053 * sin(m * rad) - 0.0069 * sin(2 * lambda * rad)
        let sinDec = sin(lambda * rad) * sin(23.4397 * rad)
        let cosDec = sqrt(1 - sinDec * sinDec)
        // -0.833 degrees: the sun's disc and the bending of light by the air, so the upper edge touches the horizon.
        let cosHour = (sin(-0.833 * rad) - sin(latitude * rad) * sinDec) / (cos(latitude * rad) * cosDec)
        guard cosHour >= -1, cosHour <= 1 else { return nil }
        let hour = acos(cosHour) / rad
        let toDate = { (j: Double) in Date(timeIntervalSince1970: (j - 2440587.5) * 86400) }
        return (toDate(transit - hour / 360), toDate(transit + hour / 360))
    }

    /// Which of sunrise and sunset comes next, and when.
    static func nextSunEvent(rise: Date, set: Date, tomorrowRise: Date?, now: Date) -> (isSunrise: Bool, time: Date)? {
        if now < rise { return (true, rise) }
        if now < set { return (false, set) }
        return tomorrowRise.map { (true, $0) }
    }

    /// How far the sun is across its daytime arc: 0 at sunrise, 1 at sunset (below 0 or above 1 means night).
    static func sunFraction(rise: Date, set: Date, now: Date) -> Double {
        let span = set.timeIntervalSince(rise)
        return span > 0 ? now.timeIntervalSince(rise) / span : 0
    }

    /// "SW", "NNE" and so on for a direction in degrees (16 points of the compass).
    static func compassPoint(_ degrees: Double) -> String {
        let names = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
        let d = degrees.truncatingRemainder(dividingBy: 360)
        let i = Int(((d < 0 ? d + 360 : d) / 22.5).rounded()) % 16
        return names[i]
    }

    /// Weekday short name for an Open-Meteo day string like "2026-06-14" (the date is a calendar date, not an instant).
    static func weekdayName(ofISODate iso: String, locale: Locale = .current) -> String {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(identifier: "UTC")
        parser.dateFormat = "yyyy-MM-dd"
        guard let d = parser.date(from: iso) else { return "" }
        let out = DateFormatter()
        out.locale = locale
        out.timeZone = TimeZone(identifier: "UTC")
        out.dateFormat = "EEE"
        return out.string(from: d)
    }

    /// How many dot columns the progress grid has (rows follow from the count).
    static func dotColumns(_ span: Span) -> Int { span == .day ? 8 : span == .month ? 10 : 13 }

    /// The hour (0 to 23) in an Open-Meteo time string like "2026-06-14T21:00".
    static func hourOf(iso: String) -> Int? {
        guard let t = iso.split(separator: "T").last, let h = Int(t.prefix(2)) else { return nil }
        return (0..<24).contains(h) ? h : nil
    }

    /// An hour as the hourly forecast labels it: "21" on a 24-hour Mac, "9p" on a 12-hour one.
    static func hourLabel(_ hour: Int, twentyFour: Bool) -> String {
        twentyFour ? String(format: "%02d", hour) : "\(hour % 12 == 0 ? 12 : hour % 12)\(hour < 12 ? "a" : "p")"
    }

    /// Rain for the location tile: "0 mm", "1.5 mm", "0.12 in".
    static func rainText(_ amount: Double, metric: Bool) -> String {
        if metric { return amount.rounded() == amount ? "\(Int(amount)) mm" : String(format: "%.1f mm", amount) }
        return amount == 0 ? "0 in" : String(format: "%.2f in", amount)
    }

    /// Checks of this group's pure logic, run by `Ledge --self-test`: (what is checked, whether it holds).
    static func selfChecks() -> [(String, Bool)] {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        utc.firstWeekday = 1
        let at = { (y: Int, mo: Int, d: Int, h: Int, mi: Int, s: Int) in utc.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))! }
        var out: [(String, Bool)] = []

        let afternoon = at(2026, 6, 14, 15, 4, 9)
        let p24 = clockParts(afternoon, twentyFour: true, calendar: utc)
        out.append(("clock 24-hour reads 15:04:09", p24.hour == "15" && p24.minute == "04" && p24.second == "09" && p24.suffix == ""))
        let p12 = clockParts(afternoon, twentyFour: false, calendar: utc)
        out.append(("clock 12-hour reads 3:04:09 PM", p12.hour == "3" && p12.suffix == "PM"))
        let midnight = clockParts(at(2026, 6, 14, 0, 30, 0), twentyFour: false, calendar: utc)
        out.append(("clock 12-hour midnight is 12 AM", midnight.hour == "12" && midnight.suffix == "AM"))
        out.append(("clock 24-hour pads the hour", clockParts(at(2026, 6, 14, 7, 0, 0), twentyFour: true, calendar: utc).hour == "07"))

        let hands = handAngles(at(2026, 6, 14, 3, 30, 0), calendar: utc)
        out.append(("analog hands at 3:30:00", abs(hands.hour - 105) < 0.001 && abs(hands.minute - 180) < 0.001 && hands.second == 0))
        out.append(("analog second hand at 15 s points at 3", handAngles(at(2026, 6, 14, 0, 0, 15), calendar: utc).second == 90))

        // 14 June 2026 is a Sunday.
        let week = weekDays(containing: at(2026, 6, 17, 9, 0, 0), calendar: utc)
        out.append(("week strip has 7 days from Sunday 14 to Saturday 20 June", week.count == 7 && utc.component(.day, from: week[0]) == 14 && utc.component(.day, from: week[6]) == 20))
        var monday = utc
        monday.firstWeekday = 2
        let mweek = weekDays(containing: at(2026, 6, 14, 9, 0, 0), calendar: monday)
        out.append(("week strip honours a Monday start (Sunday 14 June is the last day)", utc.component(.day, from: mweek[0]) == 8 && utc.component(.day, from: mweek[6]) == 14))

        out.append(("day progress at noon is one half", abs(progress(.day, at: at(2026, 6, 14, 12, 0, 0), calendar: utc) - 0.5) < 0.0001))
        // 30-day month, 15 days in at the start of the 16th.
        out.append(("month progress at the start of 16 June is one half", abs(progress(.month, at: at(2026, 6, 16, 0, 0, 0), calendar: utc) - 0.5) < 0.0001))
        out.append(("year progress at 1 January is zero", progress(.year, at: at(2026, 1, 1, 0, 0, 0), calendar: utc) == 0))
        out.append(("year progress at 2 July 2026 noon is about half", abs(progress(.year, at: at(2026, 7, 2, 12, 0, 0), calendar: utc) - 0.5) < 0.005))
        out.append(("dot counts: 24 hours, 30 days in June, 29 in Feb 2028, 52 weeks",
                    dotCount(.day, at: afternoon, calendar: utc) == 24 && dotCount(.month, at: afternoon, calendar: utc) == 30
                    && dotCount(.month, at: at(2028, 2, 10, 0, 0, 0), calendar: utc) == 29 && dotCount(.year, at: afternoon, calendar: utc) == 52))

        out.append(("stopwatch 0 reads 00:00.0", stopwatchText(0) == "00:00.0"))
        out.append(("stopwatch 187.46 s reads 03:07.4", stopwatchText(187.46) == "03:07.4"))
        out.append(("stopwatch past an hour reads 1:01:01", stopwatchText(3661.9) == "1:01:01"))
        out.append(("stopwatch ignores negative time", stopwatchText(-5) == "00:00.0"))

        // Greenwich on the June solstice: sunrise about 03:43 UTC and sunset about 20:22 UTC (04:43 and 21:22 BST).
        if let t = sunTimes(on: at(2026, 6, 21, 12, 0, 0), latitude: 51.4779, longitude: -0.0015, calendar: utc) {
            let rise = t.rise.timeIntervalSince(at(2026, 6, 21, 3, 43, 0)) / 60
            let set = t.set.timeIntervalSince(at(2026, 6, 21, 20, 22, 0)) / 60
            out.append(("sunrise at Greenwich on 21 June is within 5 min of 03:43 UTC", abs(rise) < 5))
            out.append(("sunset at Greenwich on 21 June is within 5 min of 20:22 UTC", abs(set) < 5))
        } else {
            out.append(("sun times exist at Greenwich on 21 June", false))
        }
        // New York in winter: sunrise about 12:17 UTC (7:17 EST), sunset about 21:32 UTC (4:32 PM EST) on 21 Dec.
        if let t = sunTimes(on: at(2026, 12, 21, 17, 0, 0), latitude: 40.7128, longitude: -74.006, calendar: utc) {
            out.append(("sunrise in New York on 21 Dec is within 5 min of 12:17 UTC", abs(t.rise.timeIntervalSince(at(2026, 12, 21, 12, 17, 0))) < 300))
            out.append(("sunset in New York on 21 Dec is within 5 min of 21:32 UTC", abs(t.set.timeIntervalSince(at(2026, 12, 21, 21, 32, 0))) < 300))
        } else {
            out.append(("sun times exist in New York on 21 Dec", false))
        }
        out.append(("no sunrise in the polar night (Tromso, 21 Dec)", sunTimes(on: at(2026, 12, 21, 12, 0, 0), latitude: 69.65, longitude: 18.96, calendar: utc) == nil))

        let r = at(2026, 6, 21, 4, 0, 0), s = at(2026, 6, 21, 20, 0, 0), tr = at(2026, 6, 22, 4, 0, 0)
        out.append(("next sun event before sunrise is sunrise", nextSunEvent(rise: r, set: s, tomorrowRise: tr, now: at(2026, 6, 21, 1, 0, 0))?.isSunrise == true))
        out.append(("next sun event by day is sunset", nextSunEvent(rise: r, set: s, tomorrowRise: tr, now: at(2026, 6, 21, 12, 0, 0))?.isSunrise == false))
        out.append(("next sun event after sunset is tomorrow's sunrise", nextSunEvent(rise: r, set: s, tomorrowRise: tr, now: at(2026, 6, 21, 22, 0, 0))?.time == tr))
        out.append(("sun fraction is half at midday and negative at night", abs(sunFraction(rise: r, set: s, now: at(2026, 6, 21, 12, 0, 0)) - 0.5) < 0.0001 && sunFraction(rise: r, set: s, now: at(2026, 6, 21, 1, 0, 0)) < 0))

        out.append(("compass points: 0 N, 90 E, 225 SW, 350 N, -90 W, 359 N",
                    compassPoint(0) == "N" && compassPoint(90) == "E" && compassPoint(225) == "SW" && compassPoint(350) == "N" && compassPoint(-90) == "W" && compassPoint(359) == "N"))
        out.append(("compass point 202.5 is SSW", compassPoint(202.5) == "SSW"))
        let en = Locale(identifier: "en_US")
        out.append(("14 June 2026 is a Sunday; bad date gives empty", weekdayName(ofISODate: "2026-06-14", locale: en) == "Sun" && weekdayName(ofISODate: "nope", locale: en) == ""))
        out.append(("dot columns: 8 for a day, 10 for a month, 13 for a year", dotColumns(.day) == 8 && dotColumns(.month) == 10 && dotColumns(.year) == 13))
        out.append(("hour of an Open-Meteo time", hourOf(iso: "2026-06-14T21:00") == 21 && hourOf(iso: "2026-06-14T00:00") == 0 && hourOf(iso: "junk") == nil))
        out.append(("hour labels: 24-hour 07, 12-hour 12a, 9p", hourLabel(7, twentyFour: true) == "07" && hourLabel(0, twentyFour: false) == "12a" && hourLabel(21, twentyFour: false) == "9p"))
        out.append(("rain text: 0 mm, 1.5 mm, 0.12 in, 0 in", rainText(0, metric: true) == "0 mm" && rainText(1.5, metric: true) == "1.5 mm" && rainText(0.123, metric: false) == "0.12 in" && rainText(0, metric: false) == "0 in"))
        return out
    }
}

// MARK: - Shared bits

private func hourIs24() -> Bool { FlipClockTile.usesTwentyFour }

/// A tile that opens the city popover (the same one the Weather tile has) when clicked.
private struct WeatherPopTile<Content: View>: View {
    @Environment(\.dockEdge) var dockEdge
    @ObservedObject var weather = Weather.shared
    @ViewState private var open = false
    @ViewState private var city = ""
    @ViewBuilder var content: Content

    var body: some View {
        content
            .popTap($open) { city = weather.place }
            .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) {
                VStack(alignment: .leading, spacing: 10) {
                    if let t = weather.temperature {
                        let look = Weather.look(weather.code)
                        HStack(spacing: 10) {
                            Image(systemName: look.symbol).font(.system(size: 28)).symbolRenderingMode(.hierarchical)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(Int(t.rounded()))\(weather.unit) · \(look.word)").font(.headline)
                                if let h = weather.high, let l = weather.low { Text("High \(Int(h.rounded()))°, low \(Int(l.rounded()))°").font(.subheadline).foregroundStyle(.secondary) }
                            }
                        }
                    }
                    Text("City").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        TextField("Chicago", text: $city).textFieldStyle(.roundedBorder).frame(width: 170).onSubmit { weather.setCity(city) }
                        Button("Set") { weather.setCity(city) }
                    }
                    if let e = weather.error { Text(e).font(.caption).foregroundStyle(.red) }
                    Text("The city name is sent to Open-Meteo to get its weather. Nothing else leaves your Mac.").font(.caption2).foregroundStyle(.tertiary).frame(width: 230, alignment: .leading)
                }
                .padding(14)
            }
    }
}

// MARK: - The black tile the reference uses

private let tileBlack = Color(white: 0.075)
private let greyText = Color(white: 0.56)
private let dimText = Color(white: 0.40)
private let softWhite = Color(white: 0.9)

/// A black rounded tile. Everything inside is drawn in units `u` (1 unit = one point on a 58 pt tile), so the
/// widget looks the same at any tile size.
private struct BlackTile<Content: View>: View {
    let content: (CGFloat) -> Content
    init(@ViewBuilder _ content: @escaping (CGFloat) -> Content) { self.content = content }

    var body: some View {
        GeometryReader { g in
            let u = max(0.3, g.size.height / 58)
            content(u)
                .frame(width: g.size.width, height: g.size.height)
                .background(RoundedRectangle(cornerRadius: 13 * u, style: .continuous).fill(tileBlack))
                .overlay(RoundedRectangle(cornerRadius: 13 * u, style: .continuous).strokeBorder(Color.white.opacity(0.07), lineWidth: max(0.5, 0.7 * u)))
                .contentShape(RoundedRectangle(cornerRadius: 13 * u, style: .continuous))
        }
        .environment(\.colorScheme, .dark)
    }
}

private func tf(_ size: CGFloat, _ weight: Font.Weight = .semibold, rounded: Bool = false) -> Font {
    .system(size: size, weight: weight, design: rounded ? .rounded : .default)
}

/// A weather symbol in its coloured, filled form (sun yellow, cloud grey).
private func weatherIcon(_ code: Int?, size: CGFloat) -> some View {
    Image(systemName: Weather.look(code).symbol + ".fill").font(.system(size: size)).symbolRenderingMode(.multicolor).opacity(0.8)
}

private func degrees(_ t: Double?) -> String { t.map { "\(Int($0.rounded()))°" } ?? "–" }

private func setCityText(_ u: CGFloat) -> some View {
    Text("Set a city in Weather").font(tf(12 * u, .medium)).foregroundStyle(greyText).padding(.horizontal, 8)
}

// MARK: - Hourly data

/// The next hours of the forecast, from the same public Open-Meteo endpoint the Weather tile uses.
/// Fetched once when first needed, again when the weather refreshes, and every 20 minutes.
final class HourlyWeather: ObservableObject {
    static let shared = HourlyWeather()

    struct Hour: Equatable { let hour: Int; let temperature: Double?; let code: Int? }
    @Published private(set) var hours: [Hour] = []
    /// Rain in the last hour, in mm (inches on a Mac set to US units).
    @Published private(set) var rain: Double?
    private let metric = Locale.current.measurementSystem != .us
    private var timer: Timer?
    private var bag = Set<AnyCancellable>()

    var isMetric: Bool { metric }

    private init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 20 * 60, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 60
        Weather.shared.$place.dropFirst().debounce(for: .seconds(1.5), scheduler: DispatchQueue.main).sink { [weak self] _ in self?.refresh() }.store(in: &bag)
    }

    func refresh() {
        let config = Store.shared.config
        guard let lat = config.latitude, let lon = config.longitude else { hours = []; rain = nil; return }
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.3f", lat)),
            URLQueryItem(name: "longitude", value: String(format: "%.3f", lon)),
            URLQueryItem(name: "current", value: "precipitation"),
            URLQueryItem(name: "hourly", value: "temperature_2m,weather_code"),
            URLQueryItem(name: "forecast_hours", value: "8"),
            URLQueryItem(name: "temperature_unit", value: metric ? "celsius" : "fahrenheit"),
            URLQueryItem(name: "precipitation_unit", value: metric ? "mm" : "inch"),
            URLQueryItem(name: "timezone", value: "auto"),
        ]
        var req = URLRequest(url: c.url!, timeoutInterval: 15)
        req.setValue("Ledge", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            let r = data.flatMap { try? JSONDecoder().decode(Reply.self, from: $0) }
            DispatchQueue.main.async {
                guard let self, let r else { return }
                self.rain = r.current?.precipitation
                let times = r.hourly?.time ?? []
                self.hours = times.enumerated().compactMap { i, t in
                    guard let h = TimeWidgets.hourOf(iso: t) else { return nil }
                    let temp = r.hourly?.temperature_2m.flatMap { i < $0.count ? $0[i] : nil }
                    let code = r.hourly?.weather_code.flatMap { i < $0.count ? $0[i] : nil }
                    return Hour(hour: h, temperature: temp, code: code)
                }
            }
        }.resume()
    }

    private struct Reply: Decodable {
        struct Current: Decodable { let precipitation: Double? }
        struct Hourly: Decodable { let time: [String]?; let temperature_2m: [Double?]?; let weather_code: [Int?]? }
        let current: Current?
        let hourly: Hourly?
    }
}

// MARK: - Clock with seconds

struct SecondsClockTile: View {
    let compact: Bool
    @ObservedObject var clock = Clock.shared

    var body: some View {
        let p = TimeWidgets.clockParts(clock.now, twentyFour: hourIs24())
        BlackTile { u in
            if compact {
                VStack(spacing: 0) {
                    Text("\(p.hour):\(p.minute)").font(tf(16 * u, .semibold, rounded: true)).monospacedDigit().foregroundStyle(softWhite)
                    Text(":\(p.second)").font(tf(12 * u, .medium, rounded: true)).monospacedDigit().foregroundStyle(greyText)
                }
                .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 3)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 3 * u) {
                    Text("\(p.hour):\(p.minute):\(p.second)").font(tf(26 * u, .semibold, rounded: true)).monospacedDigit().foregroundStyle(softWhite)
                    if !p.suffix.isEmpty { Text(p.suffix).font(tf(10 * u, .medium)).foregroundStyle(greyText) }
                }
                .lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 8 * u)
            }
        }
        .help(clock.now.formatted(date: .complete, time: .standard))
    }
}

// MARK: - Analog clock

struct AnalogClockTile: View {
    @ObservedObject var clock = Clock.shared

    var body: some View {
        let a = TimeWidgets.handAngles(clock.now)
        BlackTile { u in
            GeometryReader { g in
                let side = min(g.size.width, g.size.height) - 8 * u
                ZStack {
                    Circle().fill(Color(white: 0.55))
                    Circle().fill(LinearGradient(colors: [Color(white: 0.97), Color(white: 0.86)], startPoint: .top, endPoint: .bottom)).padding(1.5 * u)
                    // Sixty tick marks; the hours are longer and the quarters heavier.
                    ForEach(0..<60, id: \.self) { i in
                        let hour = i % 5 == 0, quarter = i % 15 == 0
                        Rectangle().fill(Color.black.opacity(hour ? 0.9 : 0.55))
                            .frame(width: (quarter ? 2.2 : hour ? 1.5 : 0.7) * u, height: (quarter ? 7 : hour ? 5 : 2.5) * u)
                            .offset(y: -side / 2 + (quarter ? 7.5 : hour ? 6.5 : 5) * u)
                            .rotationEffect(.degrees(Double(i) * 6))
                    }
                    hand(length: side * 0.28, width: 2.8 * u, angle: a.hour, color: .black)
                    hand(length: side * 0.40, width: 2 * u, angle: a.minute, color: .black)
                    hand(length: side * 0.43, width: 1 * u, angle: a.second, color: Color(red: 0.92, green: 0.16, blue: 0.14))
                    Circle().fill(Color(red: 0.92, green: 0.16, blue: 0.14)).frame(width: 4.5 * u, height: 4.5 * u)
                }
                .frame(width: side, height: side)
                .position(x: g.size.width / 2, y: g.size.height / 2)
            }
        }
        .help(clock.now.formatted(date: .complete, time: .standard))
    }

    /// One hand: a thin bar that starts at the centre and points up, turned to `angle`.
    private func hand(length: CGFloat, width: CGFloat, angle: Double, color: Color) -> some View {
        Capsule().fill(color).frame(width: width, height: length)
            .offset(y: -length / 2 + length * 0.1)
            .rotationEffect(.degrees(angle))
    }
}

// MARK: - Date

struct DateTile: View {
    @ObservedObject var clock = Clock.shared

    var body: some View {
        BlackTile { u in DateFace(date: clock.now, u: u) }
            .help(clock.now.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
    }
}

/// Big day number over the short month; the weekday is in the tooltip.
private struct DateFace: View {
    let date: Date
    let u: CGFloat
    var body: some View {
        VStack(spacing: 0) {
            Text(date.formatted(.dateTime.day())).font(tf(28 * u, .bold, rounded: true)).monospacedDigit().foregroundStyle(.white)
            Text(date.formatted(.dateTime.month(.abbreviated))).font(tf(12 * u, .medium, rounded: true)).foregroundStyle(greyText)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }
}

// MARK: - Week strip

struct WeekStripTile: View {
    let compact: Bool
    @ObservedObject var clock = Clock.shared
    @ObservedObject var weather = Weather.shared
    private let blue = Color(red: 0.10, green: 0.42, blue: 1.0)

    var body: some View {
        let cal = Calendar.current
        BlackTile { u in
            if compact {
                DateFace(date: clock.now, u: u)
            } else {
                VStack(alignment: .leading, spacing: 4 * u) {
                    HStack(spacing: 3 * u) {
                        Text(clock.now.formatted(.dateTime.month(.wide))).font(tf(11 * u, .bold)).foregroundStyle(.white)
                        Spacer(minLength: 4)
                        if let t = weather.temperature {
                            weatherIcon(weather.code, size: 11 * u)
                            Text("\(Int(t.rounded()))°").font(tf(11 * u, .bold, rounded: true)).foregroundStyle(softWhite)
                        }
                    }
                    HStack(spacing: 3 * u) {
                        ForEach(TimeWidgets.weekDays(containing: clock.now, calendar: cal), id: \.self) { day in
                            let today = cal.isDate(day, inSameDayAs: clock.now)
                            VStack(spacing: 0) {
                                Text(cal.shortWeekdaySymbols[cal.component(.weekday, from: day) - 1]).font(tf(9 * u, .semibold)).foregroundStyle(today ? Color.white : greyText)
                                Text("\(cal.component(.day, from: day))").font(tf(15 * u, .bold, rounded: true)).monospacedDigit().foregroundStyle(.white)
                            }
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(RoundedRectangle(cornerRadius: 7 * u, style: .continuous).fill(today ? blue : Color.white.opacity(0.07)))
                        }
                    }
                }
                .padding(.horizontal, 8 * u).padding(.vertical, 6 * u)
            }
        }
        .help(clock.now.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
    }
}

// MARK: - Day, month and year progress

struct ProgressTile: View {
    let kind: TimeWidgets.Span
    let compact: Bool
    @ObservedObject var clock = Clock.shared

    private func label(_ now: Date) -> String {
        switch kind {
        case .day: return now.formatted(.dateTime.month(.wide).day())
        case .month: return now.formatted(.dateTime.month(.wide).year())
        case .year: return now.formatted(.dateTime.year())
        }
    }

    private var title: String { kind == .day ? "day" : kind == .month ? "month" : "year" }

    var body: some View {
        let f = TimeWidgets.progress(kind, at: clock.now)
        let pct = Int((f * 100).rounded(.down))
        let n = TimeWidgets.dotCount(kind, at: clock.now)
        let cols = TimeWidgets.dotColumns(kind)
        let filled = min(n, Int((Double(n) * f).rounded(.down)))
        BlackTile { u in
            if compact {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.14), lineWidth: 4 * u)
                    Circle().trim(from: 0, to: f).stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 4 * u, lineCap: .round)).rotationEffect(.degrees(-90))
                    Text("\(pct)%").font(tf(11 * u, .bold, rounded: true)).monospacedDigit().minimumScaleFactor(0.7).lineLimit(1).foregroundStyle(.white)
                }
                .padding(9 * u)
            } else {
                VStack(alignment: .leading, spacing: 4 * u) {
                    DotGrid(count: n, filled: filled, columns: cols, gap: 2.4 * u)
                    HStack {
                        Text(label(clock.now)).font(tf(10 * u, .medium)).foregroundStyle(greyText).lineLimit(1).minimumScaleFactor(0.7)
                        Spacer(minLength: 4)
                        Text("\(pct)%").font(tf(11.5 * u, .bold, rounded: true)).monospacedDigit().foregroundStyle(Color(white: 0.82))
                    }
                }
                .padding(.horizontal, 9 * u).padding(.top, 8 * u).padding(.bottom, 7 * u)
            }
        }
        .help("\(pct)% of this \(title) has passed")
    }
}

/// Round dots in rows, filled white up to `filled`, dim after; the dots are as big as the space allows, from the left.
private struct DotGrid: View {
    let count: Int
    let filled: Int
    let columns: Int
    let gap: CGFloat

    var body: some View {
        Canvas { ctx, size in
            let rows = Int((Double(count) / Double(columns)).rounded(.up))
            let d = min((size.width - gap * CGFloat(columns - 1)) / CGFloat(columns), (size.height - gap * CGFloat(rows - 1)) / CGFloat(rows))
            guard d > 0 else { return }
            let usedWidth = d * CGFloat(columns) + gap * CGFloat(columns - 1)
            let x0 = (size.width - usedWidth) / 2
            for i in 0..<count {
                let r = i / columns, c = i % columns
                let rect = CGRect(x: x0 + CGFloat(c) * (d + gap), y: CGFloat(r) * (d + gap), width: d, height: d)
                ctx.fill(Path(ellipseIn: rect), with: .color(Color(white: i < filled ? 0.8 : 0.2).opacity(i < filled ? 1 : 0.9)))
            }
        }
    }
}

// MARK: - Sunrise and sunset

/// A shallow arc from the left edge to the right edge, peaking in the middle.
private struct SunArc: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let y0 = rect.maxY, peak = rect.minY
        p.move(to: CGPoint(x: rect.minX, y: y0))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: y0), control: CGPoint(x: rect.midX, y: 2 * peak - y0))
        return p
    }
}

struct SunTile: View {
    let compact: Bool
    @ObservedObject var clock = Clock.shared
    @ObservedObject var weather = Weather.shared
    private let store = Store.shared

    var body: some View {
        WeatherPopTile {
            BlackTile { u in
                if let lat = store.config.latitude, let lon = store.config.longitude {
                    content(lat, lon, u)
                } else if compact {
                    VStack(spacing: 2) {
                        Image(systemName: "location.slash").font(.system(size: 15 * u)).foregroundStyle(greyText)
                        Text("Set city").font(tf(9 * u)).foregroundStyle(greyText)
                    }
                } else {
                    setCityText(u)
                }
            }
        }
        .help("Sunrise and sunset in \(weather.place.isEmpty ? "your city" : weather.place), shown in this Mac's time zone")
    }

    private func timeText(_ d: Date) -> String {
        d.formatted(Date.FormatStyle().locale(.current).hour(hourIs24() ? .twoDigits(amPM: .omitted) : .defaultDigits(amPM: .abbreviated)).minute())
    }

    @ViewBuilder private func content(_ lat: Double, _ lon: Double, _ u: CGFloat) -> some View {
        let now = clock.now
        let cal = Calendar.current
        let today = TimeWidgets.sunTimes(on: now, latitude: lat, longitude: lon)
        let tomorrow = cal.date(byAdding: .day, value: 1, to: now).flatMap { TimeWidgets.sunTimes(on: $0, latitude: lat, longitude: lon) }
        if let t = today {
            if compact {
                if let next = TimeWidgets.nextSunEvent(rise: t.rise, set: t.set, tomorrowRise: tomorrow?.rise, now: now) {
                    VStack(spacing: 2) {
                        Image(systemName: next.isSunrise ? "sunrise.fill" : "sunset.fill").font(.system(size: 17 * u)).symbolRenderingMode(.multicolor)
                        Text(timeText(next.time)).font(tf(10.5 * u, .bold, rounded: true)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(.white)
                    }
                    .padding(.horizontal, 2)
                }
            } else {
                ZStack {
                    SunArc()
                        .stroke(LinearGradient(colors: [Color(white: 0.45), Color(red: 0.93, green: 0.62, blue: 0.2), Color(white: 0.45)], startPoint: .leading, endPoint: .trailing),
                                style: StrokeStyle(lineWidth: 1.6 * u, lineCap: .round))
                        .frame(maxHeight: 14 * u).frame(maxHeight: .infinity, alignment: .top).padding(.top, 9 * u)
                    VStack {
                        Spacer()
                        HStack(spacing: 4 * u) {
                            Image(systemName: "sunrise.fill").symbolRenderingMode(.multicolor).font(.system(size: 12 * u))
                            Text(timeText(t.rise)).font(tf(13 * u, .semibold, rounded: true)).monospacedDigit().foregroundStyle(softWhite)
                            Spacer(minLength: 4)
                            Text(timeText(t.set)).font(tf(13 * u, .semibold, rounded: true)).monospacedDigit().foregroundStyle(softWhite)
                            Image(systemName: "sunset.fill").symbolRenderingMode(.multicolor).font(.system(size: 12 * u))
                        }
                        .lineLimit(1).padding(.horizontal, 9 * u).padding(.bottom, 8 * u)
                    }
                }
            }
        } else {
            Text("No sunrise or sunset today").font(tf((compact ? 9 : 11) * u, .medium)).foregroundStyle(greyText).multilineTextAlignment(.center).padding(.horizontal, 4)
        }
    }
}

// MARK: - Weather with forecast (today large, three days beside it)

struct WeatherWideTile: View {
    let compact: Bool
    @ObservedObject var weather = Weather.shared

    var body: some View {
        if compact {
            // The small look is just the Weather tile.
            WeatherTile()
        } else {
            WeatherPopTile {
                BlackTile { u in
                    if let t = weather.temperature {
                        HStack(spacing: 6 * u) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text("\(Int(t.rounded()))°").font(tf(30 * u, .bold, rounded: true)).monospacedDigit().foregroundStyle(.white)
                                Text("Today").font(tf(11 * u, .medium)).foregroundStyle(greyText)
                            }
                            .lineLimit(1).fixedSize()
                            Spacer(minLength: 4 * u)
                            ForEach(Array(weather.daily.dropFirst().prefix(3).enumerated()), id: \.offset) { _, day in
                                VStack(spacing: 2 * u) {
                                    Text(TimeWidgets.weekdayName(ofISODate: day.date)).font(tf(9.5 * u, .semibold)).foregroundStyle(greyText)
                                    weatherIcon(day.code, size: 15 * u)
                                    Text(degrees(day.high)).font(tf(12 * u, .bold, rounded: true)).monospacedDigit().foregroundStyle(softWhite)
                                }
                                .frame(width: 34 * u)
                            }
                        }
                        .padding(.horizontal, 10 * u)
                    } else {
                        setCityText(u)
                    }
                }
            }
            .help(weather.temperature == nil ? "Weather: click to set your city" : "\(Weather.look(weather.code).word) in \(weather.place). Click to change the city")
        }
    }
}

// MARK: - Wind

struct WindTile: View {
    let compact: Bool
    @ObservedObject var weather = Weather.shared

    var body: some View {
        WeatherPopTile {
            BlackTile { u in
                if let speed = weather.windSpeed, let dir = weather.windDirection {
                    if compact {
                        VStack(spacing: 1) {
                            arrow(dir, size: 20 * u)
                            Text("\(Int(speed.rounded()))").font(tf(13 * u, .bold, rounded: true)).monospacedDigit().foregroundStyle(.white)
                            Text(weather.windUnit).font(tf(8.5 * u, .medium)).foregroundStyle(greyText)
                        }
                    } else {
                        HStack(spacing: 10 * u) {
                            dial(dir, u)
                            VStack(alignment: .leading, spacing: 1 * u) {
                                Text("\(Int(speed.rounded())) \(weather.windUnit)").font(tf(20 * u, .bold, rounded: true)).monospacedDigit().foregroundStyle(.white)
                                Text("\(TimeWidgets.compassPoint(dir)) wind").font(tf(11 * u, .medium)).foregroundStyle(Color(white: 0.62))
                                if let g = weather.windGusts { Text("Gusts \(Int(g.rounded())) \(weather.windUnit)").font(tf(11 * u, .medium)).foregroundStyle(dimText) }
                            }
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 8 * u)
                    }
                } else {
                    VStack(spacing: 2) {
                        Image(systemName: "wind").font(.system(size: (compact ? 16 : 18) * u)).foregroundStyle(greyText)
                        Text(compact ? "Set city" : "Set a city in Weather").font(tf((compact ? 9 : 11) * u, .medium)).foregroundStyle(greyText)
                    }
                }
            }
        }
        .help(helpText)
    }

    private var helpText: String {
        guard let speed = weather.windSpeed, let dir = weather.windDirection else { return "Wind: click to set your city" }
        var s = "Wind from the \(TimeWidgets.compassPoint(dir)) at \(Int(speed.rounded())) \(weather.windUnit)"
        if let g = weather.windGusts { s += ", gusting to \(Int(g.rounded()))" }
        return s
    }

    /// The compass dial: eight marks round a ring and the arrow in the middle.
    private func dial(_ from: Double, _ u: CGFloat) -> some View {
        let marks = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        return ZStack {
            Circle().fill(Color.white.opacity(0.04))
            Circle().stroke(Color.white.opacity(0.22), lineWidth: 1 * u)
            ForEach(0..<8, id: \.self) { i in
                let a = Double(i) * 45 * Double.pi / 180
                Text(marks[i]).font(tf((i % 2 == 0 ? 7.5 : 5.5) * u, i == 0 ? .heavy : .semibold)).foregroundStyle(i == 0 ? Color.white : greyText)
                    .offset(x: CGFloat(sin(a)) * 18.5 * u, y: -CGFloat(cos(a)) * 18.5 * u)
            }
            arrow(from, size: 18 * u)
        }
        .frame(width: 50 * u, height: 50 * u)
    }

    /// The reading says where the wind comes FROM; the arrow points where it blows TO, so it is turned half a circle.
    private func arrow(_ from: Double, size: CGFloat) -> some View {
        Image(systemName: "location.north.fill").font(.system(size: size * 0.7)).foregroundStyle(Color(white: 0.85))
            .rotationEffect(.degrees(from + 180))
    }
}

// MARK: - Hourly forecast

struct HourlyTile: View {
    let compact: Bool
    @ObservedObject var weather = Weather.shared
    @ObservedObject var hourly = HourlyWeather.shared

    var body: some View {
        WeatherPopTile {
            BlackTile { u in
                if weather.temperature == nil && hourly.hours.isEmpty {
                    setCityText(u)
                } else if compact {
                    VStack(spacing: 1 * u) {
                        Text("Now").font(tf(9.5 * u, .bold)).foregroundStyle(.white)
                        weatherIcon(weather.code ?? hourly.hours.first?.code, size: 17 * u)
                        Text(degrees(weather.temperature ?? hourly.hours.first?.temperature)).font(tf(13 * u, .bold, rounded: true)).foregroundStyle(.white)
                    }
                } else {
                    HStack(spacing: 0) {
                        ForEach(Array(hourly.hours.prefix(7).enumerated()), id: \.offset) { i, h in
                            VStack(spacing: 3 * u) {
                                Text(i == 0 ? "Now" : TimeWidgets.hourLabel(h.hour, twentyFour: hourIs24())).font(tf(10 * u, i == 0 ? .bold : .semibold)).foregroundStyle(i == 0 ? Color.white : greyText)
                                weatherIcon(h.code, size: 15 * u).frame(height: 17 * u)
                                Text(degrees(i == 0 ? (weather.temperature ?? h.temperature) : h.temperature)).font(tf(12.5 * u, .bold, rounded: true)).monospacedDigit().foregroundStyle(softWhite)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.horizontal, 6 * u)
                }
            }
        }
        .help("The next hours in \(weather.place.isEmpty ? "your city" : weather.place). Click to change the city")
    }
}

// MARK: - Conditions

struct ConditionTile: View {
    let compact: Bool
    @ObservedObject var weather = Weather.shared

    var body: some View {
        WeatherPopTile {
            BlackTile { u in
                if let t = weather.temperature {
                    let look = Weather.look(weather.code)
                    VStack(spacing: 2 * u) {
                        Image(systemName: look.symbol + ".fill").font(.system(size: (compact ? 22 : 30) * u)).symbolRenderingMode(.hierarchical).foregroundStyle(Color(white: 0.62))
                        if compact {
                            Text("\(Int(t.rounded()))°").font(tf(12.5 * u, .bold, rounded: true)).foregroundStyle(.white)
                        } else {
                            Text("\(look.word), \(Int(t.rounded()))°").font(tf(11.5 * u, .semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                        }
                    }
                    .padding(.horizontal, 4 * u)
                } else {
                    VStack(spacing: 2) {
                        Image(systemName: "location.slash").font(.system(size: 15 * u)).foregroundStyle(greyText)
                        Text("Set city").font(tf(9 * u)).foregroundStyle(greyText)
                    }
                }
            }
        }
        .help(weather.temperature == nil ? "Weather: click to set your city" : "\(Weather.look(weather.code).word) in \(weather.place)")
    }
}

// MARK: - Four-day forecast

struct Forecast4Tile: View {
    let compact: Bool
    @ObservedObject var weather = Weather.shared

    private func name(_ i: Int, _ date: String) -> String {
        i == 0 ? "Today" : i == 1 ? "Tomorrow" : TimeWidgets.weekdayName(ofISODate: date)
    }

    var body: some View {
        WeatherPopTile {
            BlackTile { u in
                let days = Array(weather.daily.prefix(4))
                if days.isEmpty {
                    if compact {
                        Image(systemName: "location.slash").font(.system(size: 15 * u)).foregroundStyle(greyText)
                    } else {
                        setCityText(u)
                    }
                } else if compact {
                    let d = days.count > 1 ? days[1] : days[0]
                    VStack(spacing: 1 * u) {
                        Text(days.count > 1 ? "Tmrw" : "Today").font(tf(9.5 * u, .semibold)).foregroundStyle(greyText)
                        weatherIcon(d.code, size: 17 * u)
                        Text(degrees(d.high)).font(tf(13 * u, .bold, rounded: true)).foregroundStyle(.white)
                    }
                } else {
                    HStack(spacing: 0) {
                        ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                            if i > 0 { Rectangle().fill(Color.white.opacity(0.08)).frame(width: 1).padding(.vertical, 8 * u) }
                            VStack(spacing: 3 * u) {
                                Text(name(i, d.date)).font(tf(9.5 * u, .semibold)).foregroundStyle(greyText).lineLimit(1).minimumScaleFactor(0.7)
                                weatherIcon(d.code, size: 16 * u).frame(height: 18 * u)
                                Text(degrees(i == 0 ? (weather.temperature ?? d.high) : d.high)).font(tf(13 * u, .bold, rounded: true)).monospacedDigit().foregroundStyle(softWhite)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.horizontal, 4 * u)
                }
            }
        }
        .help("The next four days in \(weather.place.isEmpty ? "your city" : weather.place). Click to change the city")
    }
}

// MARK: - Weather at a place

struct PlaceWeatherTile: View {
    let compact: Bool
    @ObservedObject var weather = Weather.shared
    @ObservedObject var hourly = HourlyWeather.shared

    var body: some View {
        WeatherPopTile {
            BlackTile { u in
                if let t = weather.temperature {
                    if compact {
                        VStack(spacing: 1 * u) {
                            weatherIcon(weather.code, size: 17 * u)
                            Text("\(Int(t.rounded()))°").font(tf(13 * u, .bold, rounded: true)).foregroundStyle(.white)
                            Text(weather.place.isEmpty ? "Location" : weather.place).font(tf(8 * u, .medium)).foregroundStyle(greyText).lineLimit(1).minimumScaleFactor(0.6)
                        }
                        .padding(.horizontal, 3 * u)
                    } else {
                        HStack(spacing: 6 * u) {
                            VStack(alignment: .leading, spacing: 4 * u) {
                                Text(weather.place.isEmpty ? "Location" : weather.place).font(tf(14 * u, .bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                                HStack(spacing: 8 * u) {
                                    HStack(spacing: 3 * u) {
                                        Image(systemName: "wind").font(.system(size: 10 * u))
                                        Text(weather.windSpeed.map { "\(Int($0.rounded())) \(weather.windUnit)" } ?? "–")
                                    }
                                    HStack(spacing: 3 * u) {
                                        Image(systemName: "drop.fill").font(.system(size: 10 * u))
                                        Text(hourly.rain.map { TimeWidgets.rainText($0, metric: hourly.isMetric) } ?? "–")
                                    }
                                }
                                .font(tf(10.5 * u, .medium)).foregroundStyle(greyText).lineLimit(1).fixedSize()
                            }
                            .layoutPriority(1)
                            Spacer(minLength: 2 * u)
                            weatherIcon(weather.code, size: 22 * u)
                            Text("\(Int(t.rounded()))°").font(tf(30 * u, .bold, rounded: true)).monospacedDigit().foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                        }
                        .padding(.horizontal, 10 * u)
                    }
                } else if compact {
                    VStack(spacing: 2) {
                        Image(systemName: "location.slash").font(.system(size: 15 * u)).foregroundStyle(greyText)
                        Text("Set city").font(tf(9 * u)).foregroundStyle(greyText)
                    }
                } else {
                    setCityText(u)
                }
            }
        }
        .help(weather.temperature == nil ? "Weather: click to set your city" : "\(Weather.look(weather.code).word) in \(weather.place). Click to change the city")
    }
}
// MARK: - Stopwatch

/// The stopwatch's state lives here, not in the view, so it keeps running when the tile is off screen.
final class StopwatchModel: ObservableObject {
    static let shared = StopwatchModel()
    @Published private(set) var running = false
    private var banked: TimeInterval = 0
    private var startedAt: Date?

    func elapsed(at date: Date = Date()) -> TimeInterval {
        banked + (startedAt.map { max(0, date.timeIntervalSince($0)) } ?? 0)
    }

    func toggle() {
        if running {
            banked = elapsed()
            startedAt = nil
            running = false
        } else {
            startedAt = Date()
            running = true
        }
    }

    func reset() {
        banked = 0
        startedAt = running ? Date() : nil
        objectWillChange.send()
    }
}

/// The running time, redrawn ten times a second while the watch runs and still when it does not.
private struct StopwatchReadout: View {
    @ObservedObject var model = StopwatchModel.shared
    let size: CGFloat

    var body: some View {
        Group {
            if model.running {
                TimelineView(.periodic(from: .now, by: 0.1)) { ctx in text(model.elapsed(at: ctx.date)) }
            } else {
                text(model.elapsed())
            }
        }
    }

    private func text(_ t: TimeInterval) -> some View {
        Text(TimeWidgets.stopwatchText(t)).font(.system(size: size, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
    }
}

struct StopwatchTile: View {
    let compact: Bool
    @ObservedObject var model = StopwatchModel.shared

    var body: some View {
        if compact {
            TileBox(active: model.running) {
                VStack(spacing: 1) {
                    Image(systemName: model.running ? "pause.fill" : "stopwatch").font(.system(size: 9)).foregroundStyle(.secondary)
                    StopwatchReadout(size: 12).padding(.horizontal, 2)
                }
            }
            .onTapGesture { model.toggle() }
            .contextMenu { Button("Reset") { model.reset() } }
            .help(model.running ? "Stopwatch: click to pause (right-click to reset)" : "Stopwatch: click to start (right-click to reset)")
        } else {
            TileBox(active: model.running) {
                HStack(spacing: 8) {
                    StopwatchReadout(size: 22).frame(maxWidth: .infinity, alignment: .leading)
                    button("arrow.counterclockwise", 11) { model.reset() }
                    button(model.running ? "pause.fill" : "play.fill", 14) { model.toggle() }
                }
                .padding(.horizontal, 10)
            }
            .help("Stopwatch")
        }
    }

    private func button(_ symbol: String, _ size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size)).frame(width: size * 2.3, height: size * 2.3)
                .background(Color.primary.opacity(0.12), in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

