import AppKit
import SwiftUI

/// Time and weather widgets.
enum TimeWidgets {
    static let defs: [WidgetDef] = [
        WidgetDef("secondsClock", "Clock with seconds", "Time", "clock.fill", span: 2.2) { compact in SecondsClockTile(compact: compact) },
        WidgetDef("analogClock", "Analog clock", "Time", "clock.circle") { _ in AnalogClockTile() },
        WidgetDef("date", "Date", "Time", "calendar") { _ in DateTile() },
        WidgetDef("weekStrip", "Week", "Time", "calendar.day.timeline.left", span: 4.5) { compact in WeekStripTile(compact: compact) },
        WidgetDef("dayProgress", "Day progress", "Time", "sun.max.circle", span: 2) { compact in ProgressTile(kind: .day, compact: compact) },
        WidgetDef("monthProgress", "Month progress", "Time", "calendar.circle", span: 2) { compact in ProgressTile(kind: .month, compact: compact) },
        WidgetDef("yearProgress", "Year progress", "Time", "circle.dotted", span: 2) { compact in ProgressTile(kind: .year, compact: compact) },
        WidgetDef("stopwatch", "Stopwatch", "Time", "stopwatch", span: 2.6) { compact in StopwatchTile(compact: compact) },
        WidgetDef("sun", "Sunrise and sunset", "Time", "sunrise", span: 3) { compact in SunTile(compact: compact) },
        WidgetDef("weatherWide", "Weather with forecast", "Weather", "cloud.sun.fill", span: 4.6) { compact in WeatherWideTile(compact: compact) },
        WidgetDef("wind", "Wind", "Weather", "wind", span: 3) { compact in WindTile(compact: compact) },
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

// MARK: - Clock with seconds

struct SecondsClockTile: View {
    let compact: Bool
    @ObservedObject var clock = Clock.shared

    var body: some View {
        let p = TimeWidgets.clockParts(clock.now, twentyFour: hourIs24())
        TileBox {
            if compact {
                VStack(spacing: 0) {
                    Text("\(p.hour):\(p.minute)").font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text(":\(p.second)").font(.system(size: 12, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 3)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(p.hour):\(p.minute):\(p.second)").font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit()
                    if !p.suffix.isEmpty { Text(p.suffix).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary) }
                }
                .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 8)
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
        TileBox {
            GeometryReader { g in
                let side = min(g.size.width, g.size.height) - 10
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1.5)
                    // Tick marks at the twelve hours; the quarters are a little longer.
                    ForEach(0..<12, id: \.self) { i in
                        Capsule().fill(Color.primary.opacity(i % 3 == 0 ? 0.7 : 0.35))
                            .frame(width: 1.5, height: i % 3 == 0 ? 5 : 3)
                            .offset(y: -side / 2 + (i % 3 == 0 ? 5 : 4))
                            .rotationEffect(.degrees(Double(i) * 30))
                    }
                    hand(length: side * 0.28, width: 2.6, angle: a.hour, color: .primary)
                    hand(length: side * 0.40, width: 1.8, angle: a.minute, color: .primary)
                    hand(length: side * 0.44, width: 1, angle: a.second, color: .orange)
                    Circle().fill(Color.primary).frame(width: 4, height: 4)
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
            .offset(y: -length / 2)
            .rotationEffect(.degrees(angle))
    }
}

// MARK: - Date

struct DateTile: View {
    @ObservedObject var clock = Clock.shared

    var body: some View {
        TileBox { DateFace(date: clock.now) }
            .help(clock.now.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
    }
}

/// Big day number over the short month; the weekday is in the tooltip.
private struct DateFace: View {
    let date: Date
    var body: some View {
        VStack(spacing: 0) {
            Text(date.formatted(.dateTime.day())).font(.system(size: 24, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(date.formatted(.dateTime.month(.abbreviated))).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }
}

// MARK: - Week strip

struct WeekStripTile: View {
    let compact: Bool
    @ObservedObject var clock = Clock.shared

    var body: some View {
        let cal = Calendar.current
        if compact {
            TileBox { DateFace(date: clock.now) }
                .help(clock.now.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
        } else {
            TileBox {
                VStack(alignment: .leading, spacing: 2) {
                    Text(clock.now.formatted(.dateTime.month(.wide))).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 2) {
                        ForEach(TimeWidgets.weekDays(containing: clock.now, calendar: cal), id: \.self) { day in
                            let today = cal.isDate(day, inSameDayAs: clock.now)
                            VStack(spacing: 0) {
                                Text(cal.veryShortWeekdaySymbols[cal.component(.weekday, from: day) - 1]).font(.system(size: 9, weight: .medium))
                                Text("\(cal.component(.day, from: day))").font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                            }
                            .foregroundStyle(today ? Color.white : Color.primary)
                            .frame(maxWidth: .infinity).padding(.vertical, 2)
                            .background(Capsule().fill(today ? Color.accentColor : Color.clear))
                        }
                    }
                }
                .padding(.horizontal, 8)
            }
            .help(clock.now.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
        }
    }
}

// MARK: - Day, month and year progress

struct ProgressTile: View {
    let kind: TimeWidgets.Span
    let compact: Bool
    @ObservedObject var clock = Clock.shared

    private var rows: Int { kind == .year ? 3 : 2 }

    private func label(_ now: Date) -> String {
        switch kind {
        case .day: return now.formatted(.dateTime.weekday(.wide))
        case .month: return now.formatted(.dateTime.month(.wide).year())
        case .year: return now.formatted(.dateTime.year())
        }
    }

    private var title: String { kind == .day ? "Day" : kind == .month ? "Month" : "Year" }

    var body: some View {
        let f = TimeWidgets.progress(kind, at: clock.now)
        let pct = Int((f * 100).rounded(.down))
        TileBox {
            if compact {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.15), lineWidth: 4)
                    Circle().trim(from: 0, to: f).stroke(Color.primary.opacity(0.8), style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
                    Text("\(pct)%").font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
                }
                .padding(9)
            } else {
                let n = TimeWidgets.dotCount(kind, at: clock.now)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(label(clock.now)).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(pct)%").font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    dots(count: n, fraction: f)
                }
                .padding(.horizontal, 9)
            }
        }
        .help("\(pct)% of this \(title.lowercased()) has passed")
    }

    /// The dots, row by row. Those already passed are solid; the one in progress is half.
    private func dots(count: Int, fraction: Double) -> some View {
        let cols = Int((Double(count) / Double(rows)).rounded(.up))
        let done = Double(count) * fraction
        return VStack(alignment: .leading, spacing: 2.5) {
            ForEach(0..<rows, id: \.self) { r in
                HStack(spacing: 2.5) {
                    ForEach(0..<cols, id: \.self) { c in
                        let i = r * cols + c
                        if i < count {
                            Circle().fill(Color.primary.opacity(Double(i) + 1 <= done ? 0.8 : (Double(i) < done ? 0.45 : 0.15)))
                                .aspectRatio(1, contentMode: .fit)
                        } else {
                            Color.clear.aspectRatio(1, contentMode: .fit)
                        }
                    }
                }
                .frame(maxHeight: 7)
            }
        }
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

// MARK: - Sunrise and sunset

/// A half circle from the left horizon to the right one.
private struct SunArc: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r = min(rect.width / 2, rect.height)
        p.addArc(center: CGPoint(x: rect.midX, y: rect.maxY), radius: r, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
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
            TileBox {
                if let lat = store.config.latitude, let lon = store.config.longitude {
                    content(lat, lon)
                } else if compact {
                    VStack(spacing: 2) {
                        Image(systemName: "location.slash").font(.system(size: 15))
                        Text("Set city").font(.system(size: 9, weight: .semibold))
                    }
                } else {
                    Text("Set a city in Weather").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 8)
                }
            }
        }
        .help("Sunrise and sunset in \(weather.place.isEmpty ? "your city" : weather.place), shown in this Mac's time zone")
    }

    @ViewBuilder private func content(_ lat: Double, _ lon: Double) -> some View {
        let now = clock.now
        let cal = Calendar.current
        let today = TimeWidgets.sunTimes(on: now, latitude: lat, longitude: lon)
        let tomorrow = cal.date(byAdding: .day, value: 1, to: now).flatMap { TimeWidgets.sunTimes(on: $0, latitude: lat, longitude: lon) }
        if let t = today {
            let time = { (d: Date) in d.formatted(date: .omitted, time: .shortened) }
            if compact {
                if let next = TimeWidgets.nextSunEvent(rise: t.rise, set: t.set, tomorrowRise: tomorrow?.rise, now: now) {
                    VStack(spacing: 2) {
                        Image(systemName: next.isSunrise ? "sunrise.fill" : "sunset.fill").font(.system(size: 16)).symbolRenderingMode(.multicolor)
                        Text(time(next.time)).font(.system(size: 10.5, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .padding(.horizontal, 2)
                }
            } else {
                HStack(spacing: 8) {
                    arc(fraction: TimeWidgets.sunFraction(rise: t.rise, set: t.set, now: now)).frame(width: 64, height: 36)
                    VStack(alignment: .leading, spacing: 3) {
                        row("sunrise.fill", time(t.rise))
                        row("sunset.fill", time(t.set))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 10)
            }
        } else {
            Text("No sunrise or sunset today").font(.system(size: compact ? 9 : 11, weight: .medium)).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 4)
        }
    }

    private func row(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).symbolRenderingMode(.multicolor).font(.system(size: 12)).frame(width: 16)
            Text(text).font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1)
        }
    }

    /// The sun's path with the sun on it; at night it waits at the end it will rise from, dimmed.
    private func arc(fraction f: Double) -> some View {
        GeometryReader { g in
            let r = min(g.size.width / 2, g.size.height)
            let theta = Double.pi * min(1, max(0, f))
            let day = f >= 0 && f <= 1
            ZStack {
                SunArc().stroke(Color.primary.opacity(0.2), style: StrokeStyle(lineWidth: 1.5, dash: [2, 3]))
                if day { SunArc().trim(from: 0, to: f).stroke(Color.orange.opacity(0.8), style: StrokeStyle(lineWidth: 2, lineCap: .round)) }
                Rectangle().fill(Color.primary.opacity(0.25)).frame(height: 1).position(x: g.size.width / 2, y: g.size.height)
                Circle().fill(day ? Color.orange : Color.secondary).frame(width: 8, height: 8).opacity(day ? 1 : 0.5)
                    .position(x: g.size.width / 2 - r * CGFloat(cos(theta)), y: g.size.height - r * CGFloat(sin(theta)))
            }
        }
    }
}

// MARK: - Weather with forecast

struct WeatherWideTile: View {
    let compact: Bool
    @ObservedObject var weather = Weather.shared

    var body: some View {
        if compact {
            // The small look is just the Weather tile.
            WeatherTile()
        } else {
            WeatherPopTile {
                TileBox {
                    if let t = weather.temperature {
                        HStack(spacing: 8) {
                            VStack(spacing: 1) {
                                HStack(spacing: 3) {
                                    Image(systemName: Weather.look(weather.code).symbol).font(.system(size: 15)).symbolRenderingMode(.hierarchical)
                                    Text("\(Int(t.rounded()))°").font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
                                }
                                Text("Today").font(.system(size: 9.5, weight: .medium)).foregroundStyle(.secondary)
                            }
                            .lineLimit(1).fixedSize()
                            Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 1).padding(.vertical, 10)
                            ForEach(Array(weather.daily.dropFirst().prefix(3).enumerated()), id: \.offset) { _, day in
                                VStack(spacing: 1) {
                                    Text(TimeWidgets.weekdayName(ofISODate: day.date)).font(.system(size: 9.5, weight: .medium)).foregroundStyle(.secondary)
                                    Image(systemName: Weather.look(day.code).symbol).font(.system(size: 14)).symbolRenderingMode(.hierarchical)
                                    Text(day.high.map { "\(Int($0.rounded()))°" } ?? "–").font(.system(size: 11.5, weight: .semibold, design: .rounded)).monospacedDigit()
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                        .padding(.horizontal, 10)
                    } else {
                        Text("Set a city in Weather").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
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
            TileBox {
                if let speed = weather.windSpeed, let dir = weather.windDirection {
                    if compact {
                        VStack(spacing: 1) {
                            arrow(dir, size: 20)
                            Text("\(Int(speed.rounded()))").font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                            Text(weather.windUnit).font(.system(size: 8.5)).foregroundStyle(.secondary)
                        }
                    } else {
                        HStack(spacing: 10) {
                            ZStack {
                                Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1.2)
                                Text("N").font(.system(size: 7, weight: .bold)).foregroundStyle(.secondary).offset(y: -19)
                                arrow(dir, size: 24)
                            }
                            .frame(width: 44, height: 44)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(Int(speed.rounded())) \(weather.windUnit)").font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                                Text("\(TimeWidgets.compassPoint(dir)) wind").font(.system(size: 10.5)).foregroundStyle(.secondary)
                                if let g = weather.windGusts { Text("Gusts \(Int(g.rounded()))").font(.system(size: 10.5)).foregroundStyle(.secondary) }
                            }
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 10)
                    }
                } else {
                    VStack(spacing: 2) {
                        Image(systemName: "wind").font(.system(size: compact ? 16 : 18))
                        Text(compact ? "Set city" : "Set a city in Weather").font(.system(size: compact ? 9 : 11, weight: .medium)).foregroundStyle(.secondary)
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

    /// The reading says where the wind comes FROM; the arrow points where it blows TO, so it is turned half a circle.
    private func arrow(_ from: Double, size: CGFloat) -> some View {
        Image(systemName: "location.north.fill").font(.system(size: size * 0.7)).foregroundStyle(.primary)
            .rotationEffect(.degrees(from + 180))
    }
}
