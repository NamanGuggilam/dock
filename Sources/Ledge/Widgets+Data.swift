import AppKit
import Security
import SwiftUI

/// Widgets that show numbers from outside: stocks, followers, revenue, visitors, developer services.
///
/// Real data: stock quotes (Yahoo Finance's public chart endpoint), GitHub contributions (the public contributions page)
/// and tokens (this Mac's own Claude Code logs, read locally, never uploaded). Everything that belongs to a service the
/// owner may not use (Stripe, Shopify, YouTube, ...) is one "metric" engine: each tile is a preset of it, and the owner
/// says where its number comes from (typed, or a JSON URL plus a path). Until then a tile shows "–".
enum DataWidgets {
    static let defs: [WidgetDef] = {
        var out: [WidgetDef] = [
            WidgetDef("stocks", "Stock list", "Markets", "chart.line.uptrend.xyaxis", span: 3.65) { compact in StockListTile(compact: compact) },
            WidgetDef("stockChart", "Stock chart", "Markets", "chart.xyaxis.line", span: 2.45) { compact in StockChartTile(compact: compact) },
            WidgetDef("stockDetail", "Stock detail", "Markets", "dollarsign.circle", span: 2.85) { compact in StockDetailTile(compact: compact) },
        ]
        for p in MetricPreset.all {
            out.append(WidgetDef(p.id, p.name, p.category, p.symbol, span: p.span) { compact in MetricTile(preset: p, compact: compact) })
        }
        out.append(WidgetDef("tokens7d", "Claude tokens, last 7 days", "Developer", "sparkles", span: 3.1) { compact in TokensTile(compact: compact) })
        out.append(WidgetDef("githubContrib", "GitHub contributions", "Developer", "square.grid.3x3.fill", span: 2.26) { compact in GitHubTile(compact: compact) })
        return out
    }()

    static func selfChecks() -> [(String, Bool)] {
        var c: [(String, Bool)] = []
        // JSON paths
        let json: Any = (try? JSONSerialization.jsonObject(with: Data(#"{"data":{"total":1284,"items":[{"v":"3,5"},{"v":7}],"series":[1,2,"3",null,4.5]},"flag":true}"#.utf8))) ?? [:]
        c.append(("data: json path to a number", JSONPath.value(in: json, path: "data.total") as? Int == 1284))
        c.append(("data: json path through an array", (JSONPath.value(in: json, path: "data.items[1].v") as? Int) == 7 && (JSONPath.value(in: json, path: "data.items.0.v") as? String) == "3,5"))
        c.append(("data: json path from the end and missing", (JSONPath.value(in: json, path: "data.items.-1.v") as? Int) == 7 && JSONPath.value(in: json, path: "data.nope") == nil && JSONPath.value(in: json, path: "") == nil))
        c.append(("data: json numbers", JSONPath.number(JSONPath.value(in: json, path: "data.total")) == 1284 && JSONPath.number("1,234.5") == 1234.5 && JSONPath.number(true) == nil && JSONPath.number("abc") == nil))
        c.append(("data: json number list skips what is not a number", JSONPath.numbers(JSONPath.value(in: json, path: "data.series")) == [1, 2, 3, 4.5]))
        // Formats
        c.append(("data: thousands separator style", MetricFormat.format(1284, .number, unit: "", decimal: ",") == "1\u{202F}284" && MetricFormat.format(12500, .number, unit: "", decimal: ",") == "12\u{202F}500"))
        c.append(("data: decimals and unit", MetricFormat.format(143.86, .number, unit: "US$", decimal: ",") == "143,86 US$" && MetricFormat.format(6042, .number, unit: "US$", decimal: ",") == "6\u{202F}042 US$"))
        c.append(("data: dollars", MetricFormat.format(12450, .dollars, unit: "", decimal: ".") == "$12,450" && MetricFormat.format(8920.5, .dollars, unit: "", decimal: ".") == "$8,920.50"))
        c.append(("data: compact", MetricFormat.format(12000, .compact, unit: "", decimal: ".") == "12K" && MetricFormat.format(1_200_000, .compact, unit: "", decimal: ".") == "1.2M" && MetricFormat.format(950, .compact, unit: "", decimal: ".") == "950" && MetricFormat.format(2_500_000_000, .compact, unit: "", decimal: ".") == "2.5B"))
        c.append(("data: change wording", MetricFormat.change(22) == "↑ 22%" && MetricFormat.change(-5.5) == "↓ 5.5%" && MetricFormat.change(0) == "↑ 0%"))
        // Stocks
        let yahoo = Data(#"{"chart":{"result":[{"meta":{"symbol":"AAPL","regularMarketPrice":295.95,"chartPreviousClose":292.66,"longName":"Apple Inc."},"indicators":{"quote":[{"close":[293.1,null,294.2,295.95]}]}}],"error":null}}"#.utf8)
        let q = YahooParse.parse(yahoo)
        c.append(("data: yahoo quote", q?.symbol == "AAPL" && q?.name == "Apple Inc." && q?.price == 295.95 && q?.closes == [293.1, 294.2, 295.95] && abs((q?.change ?? 0) - 3.29) < 0.0001 && abs((q?.percent ?? 0) - 1.1242) < 0.001))
        c.append(("data: yahoo errors and junk give no quote", YahooParse.parse(Data(#"{"chart":{"result":null,"error":{"code":"Not Found"}}}"#.utf8)) == nil && YahooParse.parse(Data("<html>".utf8)) == nil))
        c.append(("data: stock symbols are cleaned", StockLogic.symbols("aapl, MSFT ; nvda ,, bad!, brk-b, ^GSPC, toolongsymbolhere123") == ["AAPL", "MSFT", "NVDA", "BRK-B", "^GSPC"]))
        c.append(("data: stock text", StockLogic.signed(3.29) == "+3.29" && StockLogic.signed(-0.5) == "-0.50" && StockLogic.percent(1.1242) == "+1.12%" && StockLogic.percent(-3.789) == "-3.79%" && StockLogic.price(295.9) == "295.90"))
        // GitHub
        let html = """
        <td tabindex="0" data-ix="0" data-date="2026-12-10" id="contribution-day-component-0-0" data-level="2" class="ContributionCalendar-day"></td>
        <td tabindex="0" data-ix="1" data-date="2026-12-11" id="contribution-day-component-1-0" data-level="1" class="ContributionCalendar-day"></td>
        <td tabindex="0" data-ix="2" data-date="2026-12-12" id="contribution-day-component-2-0" data-level="3" class="ContributionCalendar-day"></td>
        <tool-tip for="contribution-day-component-0-0" class="sr-only">4 contributions on December 10th.</tool-tip>
        <tool-tip for="contribution-day-component-1-0" class="sr-only">1 contribution on December 11th.</tool-tip>
        <tool-tip for="contribution-day-component-2-0" class="sr-only">12 contributions on December 12th.</tool-tip>
        """
        let days = GitHubParse.parse(html)
        c.append(("data: github day cells", days.count == 3 && days.map(\.count) == [4, 1, 12] && days.map(\.level) == [2, 1, 3] && days.first?.date == "2026-12-10"))
        func day(_ i: Int, _ n: Int) -> GHDay { GHDay(date: String(format: "2026-12-%02d", i), count: n, level: n > 0 ? 1 : 0) }
        let s1 = GitHubLogic.stats([day(1, 0), day(2, 3), day(3, 1), day(4, 2), day(5, 0), day(6, 5), day(7, 0), day(8, 1), day(9, 1)])
        c.append(("data: github today, week and streak", s1.today == 1 && s1.week == 10 && s1.streak == 2))
        let s2 = GitHubLogic.stats([day(1, 2), day(2, 2), day(3, 0)])
        c.append(("data: github streak survives an empty today", s2.today == 0 && s2.streak == 2 && GitHubLogic.stats([]).streak == 0))
        // Tokens
        let line = #"{"message":{"id":"m1","usage":{"input_tokens":10,"cache_creation_input_tokens":500,"cache_read_input_tokens":2000,"output_tokens":40}},"timestamp":"2026-12-11T21:34:59.224Z","type":"assistant"}"#
        let p = ClaudeUsage.parse(line: Data(line.utf8))
        c.append(("data: claude log line", p?.id == "m1" && p?.totals == TokenTotals(input: 10, output: 40, cacheRead: 2000) && p?.date == ISO8601DateFormatter.fractional.date(from: "2026-12-11T21:34:59.224Z")))
        c.append(("data: claude log lines without usage are ignored", ClaudeUsage.parse(line: Data(#"{"type":"user","timestamp":"2026-12-11T21:34:59Z"}"#.utf8)) == nil && ClaudeUsage.parse(line: Data("not json output_tokens".utf8)) == nil))
        c.append(("data: claude totals", { () -> Bool in
            var seen: [String: ClaudeUsage.Entry] = [:]
            let cutoff = Date(timeIntervalSince1970: 1000)
            ClaudeUsage.add(ClaudeUsage.Entry(id: "a", date: Date(timeIntervalSince1970: 2000), totals: TokenTotals(input: 1, output: 5, cacheRead: 10)), since: cutoff, into: &seen)
            ClaudeUsage.add(ClaudeUsage.Entry(id: "a", date: Date(timeIntervalSince1970: 2000), totals: TokenTotals(input: 1, output: 9, cacheRead: 10)), since: cutoff, into: &seen)  // same message, streamed again
            ClaudeUsage.add(ClaudeUsage.Entry(id: "b", date: Date(timeIntervalSince1970: 500), totals: TokenTotals(input: 99, output: 99, cacheRead: 99)), since: cutoff, into: &seen)  // too old
            ClaudeUsage.add(ClaudeUsage.Entry(id: "c", date: Date(timeIntervalSince1970: 3000), totals: TokenTotals(input: 2, output: 3, cacheRead: 4)), since: cutoff, into: &seen)
            let t = ClaudeUsage.total(seen)
            return t == TokenTotals(input: 3, output: 12, cacheRead: 14) && t.fresh == 15
        }()))
        // Setting up
        var src = MetricSource()
        c.append(("data: a metric is not set up until it has a value or a URL", !src.isSet && { src.manual = " "; return !src.isSet }() && { src.manual = "5"; return src.isSet }() && { src.manual = ""; src.url = "https://x.test/a"; return src.isSet }()))
        c.append(("data: every preset has the rows it says", MetricPreset.all.allSatisfy { $0.rows.count == ($0.kind == .stats ? 3 : 1) } && Set(MetricPreset.all.map(\.id)).count == MetricPreset.all.count))
        c.append(("data: metric config survives a round trip", { () -> Bool in
            var cfg = MetricPreset.all[0].defaultConfig
            cfg.sources[0].url = "https://x.test/a"; cfg.sources[0].path = "data.total"; cfg.sources[0].minutes = 7
            guard let d = try? JSONEncoder().encode(cfg), let back = try? JSONDecoder().decode(MetricConfig.self, from: d) else { return false }
            return back == cfg
        }()))
        return c
    }
}

// ═══ Small shared pieces ════════════════════════════════════════════════════

private enum Ink {
    static let green = Color(red: 0.25, green: 0.85, blue: 0.45)
    static let red = Color(red: 1.0, green: 0.34, blue: 0.31)
    static let grey = Color.white.opacity(0.58)
    static let faint = Color.white.opacity(0.34)
    static let orange = Color(red: 0.98, green: 0.52, blue: 0.24)
}

private func rounded(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font { .system(size: size, weight: weight, design: .rounded) }

/// The look every tile here shares: a near-black rounded tile that lifts a little under the pointer. `content` is
/// given the tile's size, so type and spacing can follow it.
private struct DarkTile<Content: View>: View {
    var active = false
    @ViewBuilder var content: (CGSize) -> Content
    @ViewState private var hover = false

    var body: some View {
        GeometryReader { g in
            let r = min(g.size.width, g.size.height) * 0.15
            content(g.size)
                .frame(width: g.size.width, height: g.size.height)
                .background(RoundedRectangle(cornerRadius: r, style: .continuous).fill(Color(white: hover ? 0.12 : 0.075)))
                .overlay { if active { RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(Color.accentColor.opacity(0.8), lineWidth: 1.5) } }
                .contentShape(RoundedRectangle(cornerRadius: r, style: .continuous))
        }
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
    }
}

/// A line chart that fills to the bottom with a fading wash of the same colour.
private struct LineChart: View {
    let values: [Double]
    let color: Color
    var lineWidth: CGFloat = 2
    /// Where the vertical scale starts and ends, when it should not just follow the data.
    var range: ClosedRange<Double>? = nil

    var body: some View {
        GeometryReader { g in
            let pts = points(g.size)
            if pts.count > 1 {
                ZStack {
                    Path { p in
                        p.move(to: CGPoint(x: pts[0].x, y: g.size.height))
                        pts.forEach { p.addLine(to: $0) }
                        p.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: g.size.height))
                        p.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [color.opacity(0.30), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                    Path { p in
                        p.move(to: pts[0])
                        pts.dropFirst().forEach { p.addLine(to: $0) }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                }
            } else {
                // Nothing to draw yet: a flat, dim line (not data).
                Path { p in
                    p.move(to: CGPoint(x: 0, y: g.size.height * 0.7))
                    p.addLine(to: CGPoint(x: g.size.width, y: g.size.height * 0.7))
                }
                .stroke(Color.white.opacity(0.18), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            }
        }
    }

    private func points(_ size: CGSize) -> [CGPoint] {
        guard values.count > 1 else { return [] }
        let lo = range?.lowerBound ?? (values.min() ?? 0), hi = range?.upperBound ?? (values.max() ?? 1)
        let span = max(hi - lo, 1e-9)
        let inset = lineWidth
        return values.enumerated().map { i, v in
            CGPoint(x: size.width * CGFloat(i) / CGFloat(values.count - 1),
                    y: inset + (size.height - 2 * inset) * CGFloat(1 - (v - lo) / span))
        }
    }
}

// ═══ Brand marks ════════════════════════════════════════════════════════════

/// Round or rounded-square brand marks, drawn here as simple shapes in the brand's colour.
enum Brand: String, Codable {
    case ring, bars, dodo, bird, burst, shopify, resend, dub, youtube, tiktok, x
}

private struct BrandMark: View {
    let brand: Brand

    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height)
            mark(d).frame(width: d, height: d).frame(width: g.size.width, height: g.size.height)
        }
    }

    @ViewBuilder private func mark(_ d: CGFloat) -> some View {
        switch brand {
        case .ring:
            ZStack {
                Circle().fill(Color(white: 0.16))
                Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: d * 0.07).padding(d * 0.06)
                Ellipse().stroke(Color.white.opacity(0.9), lineWidth: d * 0.05).frame(width: d * 0.5, height: d * 0.72)
                Ellipse().stroke(Color.white.opacity(0.9), lineWidth: d * 0.05).frame(width: d * 0.26, height: d * 0.72)
            }
        case .bars:
            ZStack {
                Circle().fill(Color(white: 0.96))
                HStack(alignment: .center, spacing: d * 0.07) {
                    Capsule().fill(Color(red: 0.88, green: 0.45, blue: 0.36)).frame(width: d * 0.15, height: d * 0.44)
                    Capsule().fill(Color(red: 0.88, green: 0.45, blue: 0.36)).frame(width: d * 0.15, height: d * 0.6)
                }
            }
        case .dodo:
            ZStack {
                Circle().fill(Color(white: 0.97))
                Text("P").font(.system(size: d * 0.62, weight: .heavy, design: .rounded)).italic()
                    .foregroundStyle(LinearGradient(colors: [Color(red: 0.3, green: 0.45, blue: 1), Color(red: 0.6, green: 0.3, blue: 0.9)], startPoint: .top, endPoint: .bottom))
            }
        case .bird:
            ZStack {
                Circle().fill(Color(red: 0.78, green: 0.95, blue: 0.24))
                Image(systemName: "bird.fill").font(.system(size: d * 0.55, weight: .bold)).foregroundStyle(Color(red: 0.08, green: 0.16, blue: 0.08))
            }
        case .burst:
            ZStack {
                Circle().fill(Color(red: 0.92, green: 0.52, blue: 0.42))
                ForEach(0..<8, id: \.self) { i in
                    Capsule().fill(Color.white.opacity(0.95)).frame(width: d * 0.075, height: d * 0.6).rotationEffect(.degrees(Double(i) * 22.5))
                }
            }
        case .shopify:
            ZStack {
                RoundedRectangle(cornerRadius: d * 0.22, style: .continuous).fill(Color(white: 0.97))
                Circle().trim(from: 0.5, to: 1).stroke(Color(red: 0.36, green: 0.55, blue: 0.2), lineWidth: d * 0.06).frame(width: d * 0.3, height: d * 0.3).offset(y: -d * 0.2)
                RoundedRectangle(cornerRadius: d * 0.08, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.62, green: 0.78, blue: 0.27), Color(red: 0.38, green: 0.6, blue: 0.2)], startPoint: .top, endPoint: .bottom))
                    .frame(width: d * 0.56, height: d * 0.58).offset(y: d * 0.08)
                Text("S").font(.system(size: d * 0.42, weight: .heavy, design: .rounded)).italic().foregroundStyle(.white).offset(y: d * 0.09)
            }
        case .resend:
            ZStack {
                RoundedRectangle(cornerRadius: d * 0.2, style: .continuous).fill(Color(white: 0.04))
                RoundedRectangle(cornerRadius: d * 0.2, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                Text("R").font(.system(size: d * 0.66, weight: .black, design: .serif))
                    .foregroundStyle(LinearGradient(colors: [.white, Color(white: 0.55)], startPoint: .top, endPoint: .bottom))
            }
        case .dub:
            ZStack {
                Circle().fill(Color(white: 0.97))
                Text("d").font(.system(size: d * 0.8, weight: .black, design: .rounded)).foregroundStyle(Color(white: 0.05)).offset(x: d * 0.01, y: -d * 0.03)
            }
        case .youtube:
            ZStack {
                Circle().fill(Color(red: 0.92, green: 0.23, blue: 0.23))
                RoundedRectangle(cornerRadius: d * 0.11, style: .continuous).fill(.white).frame(width: d * 0.56, height: d * 0.4)
                Image(systemName: "play.fill").font(.system(size: d * 0.2)).foregroundStyle(Color(red: 0.92, green: 0.23, blue: 0.23)).offset(x: d * 0.01)
            }
        case .tiktok:
            ZStack {
                Circle().fill(Color(white: 0.95))
                Image(systemName: "music.note").font(.system(size: d * 0.52, weight: .black)).foregroundStyle(Color(red: 0.15, green: 0.9, blue: 0.9)).offset(x: -d * 0.03, y: d * 0.01)
                Image(systemName: "music.note").font(.system(size: d * 0.52, weight: .black)).foregroundStyle(Color(red: 1, green: 0.15, blue: 0.35)).offset(x: d * 0.03, y: -d * 0.01)
                Image(systemName: "music.note").font(.system(size: d * 0.52, weight: .black)).foregroundStyle(.black)
            }
        case .x:
            ZStack {
                Circle().fill(Color.black)
                Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: max(1, d * 0.012))
                Path { p in
                    p.move(to: CGPoint(x: d * 0.3, y: d * 0.26)); p.addLine(to: CGPoint(x: d * 0.7, y: d * 0.74))
                }.stroke(Color.white, style: StrokeStyle(lineWidth: d * 0.09, lineCap: .butt))
                Path { p in
                    p.move(to: CGPoint(x: d * 0.72, y: d * 0.26)); p.addLine(to: CGPoint(x: d * 0.28, y: d * 0.74))
                }.stroke(Color.white, style: StrokeStyle(lineWidth: d * 0.035, lineCap: .butt))
            }
        }
    }
}

// ═══ JSON paths and number formatting ═══════════════════════════════════════

enum JSONPath {
    /// The value at a dot-path such as `data.total`, `items[0].v` or `items.-1` (negative counts from the end).
    static func value(in root: Any, path: String) -> Any? {
        let tokens = path.split(whereSeparator: { ".[] \t".contains($0) }).map(String.init)
        guard !tokens.isEmpty else { return nil }
        var cur: Any = root
        for t in tokens {
            if let dict = cur as? [String: Any] {
                guard let next = dict[t] else { return nil }
                cur = next
            } else if let arr = cur as? [Any], let i = Int(t) {
                let k = i < 0 ? arr.count + i : i
                guard arr.indices.contains(k) else { return nil }
                cur = arr[k]
            } else {
                return nil
            }
        }
        return cur is NSNull ? nil : cur
    }

    /// A number out of a JSON value: a number, or a string that holds one ("1,234.5"). Booleans are not numbers.
    static func number(_ v: Any?) -> Double? {
        if let n = v as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return n.doubleValue
        }
        if let s = v as? String {
            let t = s.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
            return Double(t)
        }
        return nil
    }

    /// The numbers in a JSON array (anything in it that is not a number is skipped).
    static func numbers(_ v: Any?) -> [Double] {
        (v as? [Any])?.compactMap { number($0) } ?? []
    }
}

enum ValueFormat: String, Codable, CaseIterable {
    case number, dollars, compact, raw
    var title: String {
        switch self {
        case .number: return "Number (1 284)"
        case .dollars: return "Dollars ($12,450)"
        case .compact: return "Short (12K, 1.2M)"
        case .raw: return "As it comes"
        }
    }
}

enum MetricFormat {
    static let thin = "\u{202F}"

    static func format(_ v: Double, _ f: ValueFormat, unit: String, decimal: String = Locale.current.decimalSeparator ?? ".") -> String {
        var s: String
        switch f {
        case .number:
            s = grouped(v, sep: thin, decimal: decimal)
        case .dollars:
            s = (v < 0 ? "-$" : "$") + grouped(abs(v), sep: ",", decimal: ".")
        case .compact:
            s = compact(v)
        case .raw:
            s = v == v.rounded() && abs(v) < 1e15 ? String(Int(v)) : String(v)
        }
        let u = unit.trimmingCharacters(in: .whitespaces)
        return u.isEmpty ? s : s + " " + u
    }

    /// 1284 → "1 284", 143.86 → "143,86": whole numbers have no decimals, others two.
    static func grouped(_ v: Double, sep: String, decimal: String) -> String {
        let whole = abs(v - v.rounded()) < 0.005
        let text = String(format: whole ? "%.0f" : "%.2f", abs(v))
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        var digits = Array(parts[0]), out = ""
        while digits.count > 3 {
            out = sep + String(digits.suffix(3)) + out
            digits.removeLast(3)
        }
        out = String(digits) + out
        if parts.count > 1 { out += decimal + parts[1] }
        return (v < 0 ? "-" : "") + out
    }

    /// 12000 → "12K", 1200000 → "1.2M", 950 → "950".
    static func compact(_ v: Double) -> String {
        let a = abs(v)
        let units: [(Double, String)] = [(1e12, "T"), (1e9, "B"), (1e6, "M"), (1e3, "K")]
        for (size, mark) in units where a >= size {
            let x = a / size
            var t = String(format: x < 100 ? "%.1f" : "%.0f", x)
            if t.hasSuffix(".0") { t.removeLast(2) }
            return (v < 0 ? "-" : "") + t + mark
        }
        return (v < 0 ? "-" : "") + String(format: "%.0f", a)
    }

    /// "↑ 22%" or "↓ 5.3%".
    static func change(_ pct: Double) -> String {
        var t = String(format: "%.1f", abs(pct))
        if t.hasSuffix(".0") { t.removeLast(2) }
        return (pct < 0 ? "↓ " : "↑ ") + t + "%"
    }
}

// ═══ Keychain (the secrets typed into a metric's popover) ═══════════════════

enum MetricKeychain {
    static let service = "com.naman.ledge.metric"

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    static func get(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ account: String, _ value: String) {
        SecItemDelete(query(account) as CFDictionary)
        guard !value.isEmpty else { return }
        var q = query(account)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        SecItemAdd(q as CFDictionary, nil)
    }
}

// ═══ The metric engine ══════════════════════════════════════════════════════

/// Where one number comes from: typed by hand, or a JSON URL plus a path to the value.
struct MetricSource: Codable, Equatable {
    var label = ""
    var manual = ""
    var manualChange = ""
    var url = ""
    var path = ""
    var sparkPath = ""
    var changePath = ""
    var minutes = 15
    var format: ValueFormat = .number
    var unit = ""

    var isSet: Bool {
        !manual.trimmingCharacters(in: .whitespaces).isEmpty || !url.trimmingCharacters(in: .whitespaces).isEmpty
    }
    /// What decides whether a fetch has to be made again.
    var signature: String { [url, path, sparkPath, changePath, String(minutes)].joined(separator: "\u{1}") }
}

struct MetricConfig: Codable, Equatable {
    var caption: String
    var badge: String
    var sources: [MetricSource]
}

enum MetricKind { case big, stats, follow }

/// One tile of the metric engine: how it looks and what its defaults are.
struct MetricPreset {
    struct Row { let label: String; let format: ValueFormat; let unit: String; let delta: Bool }
    let id: String, name: String, category: String, symbol: String
    let span: CGFloat
    let kind: MetricKind
    let brand: Brand
    let caption: String
    var badge = ""
    var spark = false
    var rows: [Row]

    var defaultConfig: MetricConfig {
        MetricConfig(caption: caption, badge: badge, sources: rows.map { MetricSource(label: $0.label, format: $0.format, unit: $0.unit) })
    }

    static let all: [MetricPreset] = [
        MetricPreset(id: "metricRevenue", name: "Revenue (net, 30 days)", category: "Business", symbol: "dollarsign.circle", span: 2.35, kind: .big, brand: .ring,
                     caption: "net revenue · last 30 days", rows: [Row(label: "", format: .dollars, unit: "", delta: false)]),
        MetricPreset(id: "metricVisitorsSpark", name: "Visitors with graph", category: "Business", symbol: "person.2.wave.2", span: 3.75, kind: .big, brand: .bars,
                     caption: "visitors · last 7d", spark: true, rows: [Row(label: "", format: .number, unit: "", delta: false)]),
        MetricPreset(id: "metricVisitors", name: "Visitors", category: "Business", symbol: "person.2", span: 2.35, kind: .big, brand: .dodo,
                     caption: "visitors · last 7d", rows: [Row(label: "", format: .number, unit: "", delta: false)]),
        MetricPreset(id: "metricRevenue2", name: "Revenue (net)", category: "Business", symbol: "banknote", span: 2.35, kind: .big, brand: .bird,
                     caption: "net revenue · last 30 days", rows: [Row(label: "", format: .dollars, unit: "", delta: false)]),
        MetricPreset(id: "shopify", name: "Shopify", category: "Business", symbol: "bag", span: 4, kind: .stats, brand: .shopify, caption: "", badge: "7D",
                     rows: [Row(label: "Sales", format: .number, unit: "US$", delta: true), Row(label: "Orders", format: .number, unit: "", delta: true), Row(label: "AVG Order", format: .number, unit: "US$", delta: true)]),
        MetricPreset(id: "resend", name: "Resend", category: "Developer", symbol: "envelope", span: 3.1, kind: .stats, brand: .resend, caption: "",
                     rows: [Row(label: "Sent today", format: .number, unit: "", delta: false), Row(label: "Delivered", format: .raw, unit: "%", delta: false), Row(label: "This month", format: .number, unit: "", delta: false)]),
        MetricPreset(id: "dub", name: "Dub", category: "Developer", symbol: "link", span: 3.1, kind: .stats, brand: .dub, caption: "", badge: "7D",
                     rows: [Row(label: "Clicks", format: .number, unit: "", delta: false), Row(label: "Leads", format: .number, unit: "", delta: false), Row(label: "Sales", format: .number, unit: "", delta: false)]),
        MetricPreset(id: "youtubeSubs", name: "YouTube subscribers", category: "Business", symbol: "play.rectangle", span: 2.1, kind: .follow, brand: .youtube,
                     caption: "subscribers", rows: [Row(label: "", format: .compact, unit: "", delta: false)]),
        MetricPreset(id: "tiktokFollowers", name: "TikTok followers", category: "Business", symbol: "music.note", span: 2.1, kind: .follow, brand: .tiktok,
                     caption: "followers", rows: [Row(label: "", format: .compact, unit: "", delta: false)]),
        MetricPreset(id: "xFollowers", name: "X followers", category: "Business", symbol: "xmark", span: 2.1, kind: .follow, brand: .x,
                     caption: "followers", rows: [Row(label: "", format: .compact, unit: "", delta: false)]),
    ]
}

/// Every metric tile's settings, kept in UserDefaults (the secrets are not: they live in the Keychain).
final class MetricConfigs: ObservableObject {
    static let shared = MetricConfigs()
    @Published private var stored: [String: MetricConfig] = [:]

    private static func key(_ id: String) -> String { "data.metric." + id }

    func config(_ p: MetricPreset) -> MetricConfig {
        if let c = stored[p.id] { return c }
        if let data = UserDefaults.standard.data(forKey: MetricConfigs.key(p.id)), let c = try? JSONDecoder().decode(MetricConfig.self, from: data), c.sources.count == p.rows.count {
            DispatchQueue.main.async { self.stored[p.id] = c }
            return c
        }
        return p.defaultConfig
    }

    func set(_ p: MetricPreset, _ c: MetricConfig) {
        stored[p.id] = c
        if let data = try? JSONEncoder().encode(c) { UserDefaults.standard.set(data, forKey: MetricConfigs.key(p.id)) }
    }

    func reset(_ p: MetricPreset) {
        stored[p.id] = nil
        UserDefaults.standard.removeObject(forKey: MetricConfigs.key(p.id))
        for i in p.rows.indices { MetricKeychain.set(MetricStore.account(p.id, i), "") }
        objectWillChange.send()
    }
}

/// What a source currently shows.
struct MetricState: Equatable {
    var number: Double?
    var text: String?
    var change: Double?
    var spark: [Double] = []
    var error: String?
}

/// What a tile draws for one source.
struct MetricDisplay {
    var text: String?
    var change: Double?
    var spark: [Double]
}

/// Fetches the JSON sources, off the main thread, and refreshes each every N minutes.
final class MetricStore: ObservableObject {
    static let shared = MetricStore()
    @Published private(set) var states: [String: MetricState] = [:]
    private var timers: [String: Timer] = [:]
    private var signatures: [String: String] = [:]

    static func account(_ id: String, _ i: Int) -> String { "\(id).\(i)" }

    /// What to draw for a source: typed values straight away, fetched ones when they have arrived.
    func display(_ account: String, _ src: MetricSource) -> MetricDisplay {
        if src.url.trimmingCharacters(in: .whitespaces).isEmpty {
            let t = src.manual.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { return MetricDisplay(text: nil, change: nil, spark: []) }
            let text = JSONPath.number(t).map { MetricFormat.format($0, src.format, unit: src.unit) } ?? t
            return MetricDisplay(text: text, change: JSONPath.number(src.manualChange), spark: [])
        }
        let s = states[account]
        let text = s?.number.map { MetricFormat.format($0, src.format, unit: src.unit) } ?? s?.text
        return MetricDisplay(text: text, change: s?.change, spark: s?.spark ?? [])
    }

    func error(_ account: String) -> String? { states[account]?.error }

    /// Start (or restart) the refresh of each source that has a URL. Unchanged sources are left alone unless `force`.
    func configure(id: String, sources: [MetricSource], force: Bool = false) {
        for (i, src) in sources.enumerated() {
            let acct = MetricStore.account(id, i)
            guard URL(string: src.url.trimmingCharacters(in: .whitespaces)) != nil, !src.url.trimmingCharacters(in: .whitespaces).isEmpty else {
                timers[acct]?.invalidate(); timers[acct] = nil; signatures[acct] = nil
                if states[acct] != nil { states[acct] = nil }
                continue
            }
            if !force, signatures[acct] == src.signature, timers[acct] != nil { continue }
            signatures[acct] = src.signature
            timers[acct]?.invalidate()
            fetch(acct, src)
            let t = Timer.scheduledTimer(withTimeInterval: Double(max(1, src.minutes)) * 60, repeats: true) { [weak self] _ in self?.fetch(acct, src) }
            timers[acct] = t
        }
    }

    private func fetch(_ account: String, _ src: MetricSource) {
        let urlText = src.url.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: urlText), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            publish(account, MetricState(error: "Not a web address")); return
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.setValue("Ledge", forHTTPHeaderField: "User-Agent")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if let auth = MetricKeychain.get(account), !auth.isEmpty { req.setValue(auth, forHTTPHeaderField: "Authorization") }
            URLSession.shared.dataTask(with: req) { data, response, error in
                let state = MetricStore.read(data: data, status: (response as? HTTPURLResponse)?.statusCode, failure: error, src: src)
                self?.publish(account, state)
            }.resume()
        }
    }

    /// Turn a response into what the tile shows.
    static func read(data: Data?, status: Int?, failure: Error?, src: MetricSource) -> MetricState {
        if let failure { return MetricState(error: failure.localizedDescription) }
        if let status, !(200..<300).contains(status) { return MetricState(error: "The server said \(status)") }
        guard let data, let root = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return MetricState(error: "Not JSON") }
        let found = JSONPath.value(in: root, path: src.path)
        var st = MetricState()
        if let n = JSONPath.number(found) { st.number = n } else if let s = found as? String { st.text = s } else { st.error = "Nothing at \"\(src.path)\"" }
        if !src.sparkPath.isEmpty { st.spark = JSONPath.numbers(JSONPath.value(in: root, path: src.sparkPath)) }
        if !src.changePath.isEmpty { st.change = JSONPath.number(JSONPath.value(in: root, path: src.changePath)) }
        return st
    }

    private func publish(_ account: String, _ state: MetricState) {
        DispatchQueue.main.async {
            // A failed refresh keeps the last good numbers on screen.
            if state.error != nil, var old = self.states[account], old.error == nil { old.error = state.error; self.states[account] = old } else { self.states[account] = state }
        }
    }
}

// ═══ The metric tiles ═══════════════════════════════════════════════════════

private let setUpText = "Click to set up"

struct MetricTile: View {
    let preset: MetricPreset
    let compact: Bool
    @Environment(\.dockEdge) var dockEdge
    @ObservedObject private var configs = MetricConfigs.shared
    @ObservedObject private var store = MetricStore.shared
    @ViewState private var open = false

    var body: some View {
        let cfg = configs.config(preset)
        let shown = cfg.sources.enumerated().map { store.display(MetricStore.account(preset.id, $0.offset), $0.element) }
        let ready = cfg.sources.contains { $0.isSet }
        DarkTile(active: open) { size in
            switch preset.kind {
            case .big:
                BigNumberFace(size: size, compact: compact, number: shown[0].text ?? "–", caption: ready ? cfg.caption : setUpText, brand: preset.brand,
                              showSpark: preset.spark, spark: shown[0].spark, sparkColor: Ink.orange)
            case .follow:
                FollowFace(size: size, compact: compact, number: shown[0].text ?? "–", caption: ready ? cfg.caption : setUpText, brand: preset.brand)
            case .stats:
                StatsFace(size: size, compact: compact, brand: preset.brand, badge: cfg.badge, labels: cfg.sources.map(\.label), values: shown)
            }
        }
        .popTap($open)
        .onAppear { store.configure(id: preset.id, sources: cfg.sources) }
        .help(helpText(cfg, shown))
        .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) { MetricEditor(preset: preset) }
    }

    private func helpText(_ cfg: MetricConfig, _ shown: [MetricDisplay]) -> String {
        if !cfg.sources.contains(where: { $0.isSet }) { return "\(preset.name): click to set where the number comes from" }
        if let e = cfg.sources.indices.compactMap({ store.error(MetricStore.account(preset.id, $0)) }).first { return "\(preset.name): \(e). Click to change" }
        return "\(preset.name). Click to change"
    }
}

/// "$12,450 / net revenue · last 30 days" with a round brand badge at the top right, and optionally a sparkline.
private struct BigNumberFace: View {
    let size: CGSize
    let compact: Bool
    let number: String
    let caption: String
    var extra: String? = nil
    let brand: Brand
    var showSpark = false
    var spark: [Double] = []
    var sparkColor: Color = Ink.orange

    var body: some View {
        let h = size.height, w = size.width
        if compact {
            let s = min(w, h)
            VStack(alignment: .leading, spacing: s * 0.02) {
                Spacer(minLength: 0)
                Text(number).font(rounded(s * (extra == nil ? 0.27 : 0.23))).lineLimit(1).minimumScaleFactor(0.45).foregroundStyle(.white)
                Text(caption).font(.system(size: s * 0.12, weight: .medium)).foregroundStyle(Ink.grey).lineLimit(2).minimumScaleFactor(0.8)
                if let extra { Text(extra).font(.system(size: s * 0.11, weight: .medium)).foregroundStyle(Ink.faint).lineLimit(1).minimumScaleFactor(0.7) }
                if showSpark { LineChart(values: spark, color: sparkColor, lineWidth: max(1, s * 0.02)).frame(height: s * 0.18).padding(.top, s * 0.04) }
            }
            .padding(EdgeInsets(top: s * 0.1, leading: s * 0.1, bottom: s * 0.1, trailing: s * 0.1))
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .topTrailing) { BrandMark(brand: brand).frame(width: s * 0.25, height: s * 0.25).padding(.top, s * 0.07).padding(.trailing, s * 0.07) }
        } else {
            let hasExtra = extra != nil
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: h * (hasExtra ? 0.03 : 0.025)) {
                    Text(number).font(rounded(h * 0.29)).lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(.white)
                    Text(caption).font(.system(size: h * 0.13, weight: .medium)).foregroundStyle(Ink.grey).lineLimit(1).minimumScaleFactor(0.7)
                    if let extra { Text(extra).font(.system(size: h * 0.115, weight: .medium)).foregroundStyle(Ink.faint).lineLimit(1).minimumScaleFactor(0.7) }
                }
                .padding(.leading, h * 0.09).padding(.trailing, h * 0.35)
                .padding(.top, h * (showSpark ? 0.08 : hasExtra ? 0.12 : 0.22))
                if showSpark {
                    LineChart(values: spark, color: sparkColor, lineWidth: max(1.5, h * 0.022))
                        .frame(width: w - h * 0.16, height: h * 0.27)
                        .offset(x: h * 0.08, y: h * 0.66)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .topTrailing) { BrandMark(brand: brand).frame(width: h * 0.27, height: h * 0.27).padding(.top, h * 0.07).padding(.trailing, h * 0.075) }
        }
    }
}

/// A round brand mark at the left with the count and what it counts.
private struct FollowFace: View {
    let size: CGSize
    let compact: Bool
    let number: String
    let caption: String
    let brand: Brand

    var body: some View {
        let h = size.height, w = size.width
        if compact {
            let s = min(w, h)
            VStack(spacing: s * 0.02) {
                BrandMark(brand: brand).frame(width: s * 0.44, height: s * 0.44)
                Text(number).font(rounded(s * 0.25)).lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(.white).padding(.top, s * 0.03)
                Text(caption).font(.system(size: s * 0.12, weight: .semibold)).foregroundStyle(Ink.grey).lineLimit(1).minimumScaleFactor(0.6)
            }
            .padding(s * 0.08)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(spacing: h * 0.14) {
                BrandMark(brand: brand).frame(width: h * 0.7, height: h * 0.7)
                VStack(alignment: .leading, spacing: h * 0.02) {
                    Text(number).font(rounded(h * 0.31)).lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(.white)
                    Text(caption).font(.system(size: h * 0.135, weight: .semibold)).foregroundStyle(Ink.grey).lineLimit(1).minimumScaleFactor(0.6)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, h * 0.05).padding(.trailing, h * 0.08)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

/// A large brand icon with a small period badge, and three rows: label at the left, value (and its change) at the right.
private struct StatsFace: View {
    let size: CGSize
    let compact: Bool
    let brand: Brand
    let badge: String
    let labels: [String]
    let values: [MetricDisplay]

    var body: some View {
        let h = size.height, w = size.width
        if compact {
            let s = min(w, h)
            VStack(alignment: .leading, spacing: s * 0.02) {
                icon(s * 0.46, s)
                Spacer(minLength: 0)
                Text(values[0].text ?? "–").font(rounded(s * 0.2)).lineLimit(1).minimumScaleFactor(0.45).foregroundStyle(.white)
                Text(labels[0]).font(.system(size: s * 0.12, weight: .semibold)).foregroundStyle(Ink.grey).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(s * 0.1)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            HStack(spacing: h * 0.2) {
                icon(h * 0.71, h)
                VStack(spacing: h * 0.075) {
                    ForEach(labels.indices, id: \.self) { i in row(i, h) }
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.leading, h * 0.19).padding(.trailing, h * 0.2)
            .frame(width: w, height: h)
        }
    }

    private func icon(_ d: CGFloat, _ unit: CGFloat) -> some View {
        BrandMark(brand: brand).frame(width: d, height: d)
            .overlay(alignment: .bottomLeading) {
                if !badge.isEmpty {
                    Text(badge).font(rounded(d * 0.15, .heavy)).foregroundStyle(.white).padding(.horizontal, d * 0.07).padding(.vertical, d * 0.02)
                        .background(Capsule().fill(Color(white: 0.12)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.3), lineWidth: 0.6))
                        .offset(x: -d * 0.04, y: d * 0.04)
                }
            }
    }

    private func row(_ i: Int, _ h: CGFloat) -> some View {
        HStack(spacing: h * 0.04) {
            Text(labels[i]).font(.system(size: h * 0.135, weight: .semibold)).foregroundStyle(Ink.grey).lineLimit(1).minimumScaleFactor(0.6)
            Spacer(minLength: h * 0.05)
            Text(values[i].text ?? "–").font(rounded(h * 0.135)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(.white)
            if let c = values[i].change {
                Text(MetricFormat.change(c)).font(.system(size: h * 0.115, weight: .semibold)).foregroundStyle(c < 0 ? Ink.red : Ink.green).lineLimit(1).minimumScaleFactor(0.6)
            }
        }
    }
}

// ── The popover where a metric is set up ──

private struct MetricEditor: View {
    let preset: MetricPreset
    @ObservedObject private var configs = MetricConfigs.shared
    @ObservedObject private var store = MetricStore.shared
    @ViewState private var secrets: [String] = []

    var body: some View {
        let cfg = configs.config(preset)
        VStack(alignment: .leading, spacing: 10) {
            Text(preset.name).font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if preset.kind != .stats {
                        field("Caption", "for example \(preset.caption)", Binding(get: { cfg.caption }, set: { var c = cfg; c.caption = $0; configs.set(preset, c) }))
                    } else {
                        field("Badge", "for example 7D (empty for none)", Binding(get: { cfg.badge }, set: { var c = cfg; c.badge = $0; configs.set(preset, c) }))
                    }
                    ForEach(cfg.sources.indices, id: \.self) { i in sourceEditor(cfg, i) }
                }
                .padding(.trailing, 6)
            }
            .frame(maxHeight: 430)
            Text("Secrets go in the macOS Keychain, not in preferences. Nothing is sent anywhere except the address you type.")
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Refresh now") { store.configure(id: preset.id, sources: configs.config(preset).sources, force: true) }
                Spacer()
                Button("Reset") { configs.reset(preset); secrets = Array(repeating: "", count: preset.rows.count); store.configure(id: preset.id, sources: preset.defaultConfig.sources, force: true) }
            }
        }
        .padding(12).frame(width: 320)
        .onAppear { secrets = preset.rows.indices.map { MetricKeychain.get(MetricStore.account(preset.id, $0)) ?? "" } }
        .onDisappear { store.configure(id: preset.id, sources: configs.config(preset).sources, force: true) }
    }

    private func field(_ title: String, _ prompt: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField(prompt, text: text).textFieldStyle(.roundedBorder)
        }
    }

    private func sourceEditor(_ cfg: MetricConfig, _ i: Int) -> some View {
        let src = cfg.sources[i]
        let set = { (edit: (inout MetricSource) -> Void) in var c = configs.config(preset); edit(&c.sources[i]); configs.set(preset, c) }
        let acct = MetricStore.account(preset.id, i)
        return VStack(alignment: .leading, spacing: 8) {
            if preset.kind == .stats { field("Row \(i + 1) label", preset.rows[i].label, Binding(get: { src.label }, set: { v in set { $0.label = v } })) }
            Picker("", selection: Binding(get: { src.url.isEmpty && !src.isSet ? 0 : (src.url.isEmpty ? 0 : 1) }, set: { v in set { if v == 0 { $0.url = "" } else if $0.url.isEmpty { $0.url = "https://" } } })) {
                Text("Typed by hand").tag(0)
                Text("From a JSON URL").tag(1)
            }
            .pickerStyle(.segmented).labelsHidden()
            if src.url.isEmpty {
                field("Value", "for example 1284", Binding(get: { src.manual }, set: { v in set { $0.manual = v } }))
                if preset.rows[i].delta { field("Change in %", "for example 22", Binding(get: { src.manualChange }, set: { v in set { $0.manualChange = v } })) }
            } else {
                field("Address (JSON)", "https://api.example.com/stats", Binding(get: { src.url }, set: { v in set { $0.url = v } }))
                field("Path to the value", "data.total", Binding(get: { src.path }, set: { v in set { $0.path = v } }))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Authorization header (optional)").font(.caption).foregroundStyle(.secondary)
                    SecureField("Bearer …", text: Binding(get: { secrets.indices.contains(i) ? secrets[i] : "" }, set: { v in
                        if secrets.indices.contains(i) { secrets[i] = v }
                        MetricKeychain.set(acct, v)
                    })).textFieldStyle(.roundedBorder)
                }
                if preset.spark { field("Path to a list of numbers (graph)", "data.daily", Binding(get: { src.sparkPath }, set: { v in set { $0.sparkPath = v } })) }
                if preset.rows[i].delta { field("Path to the change in %", "data.change", Binding(get: { src.changePath }, set: { v in set { $0.changePath = v } })) }
                Stepper("Refresh every \(src.minutes) min", value: Binding(get: { src.minutes }, set: { v in set { $0.minutes = v } }), in: 1...240)
                if let e = store.error(acct) { Text(e).font(.caption).foregroundStyle(Ink.red) }
            }
            HStack {
                Picker("Show as", selection: Binding(get: { src.format }, set: { v in set { $0.format = v } })) {
                    ForEach(ValueFormat.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().frame(maxWidth: 170)
                TextField("unit", text: Binding(get: { src.unit }, set: { v in set { $0.unit = v } })).textFieldStyle(.roundedBorder).frame(width: 70)
            }
        }
        .padding(8).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// ═══ Stocks ═════════════════════════════════════════════════════════════════

struct Quote: Equatable {
    var symbol: String
    var name: String
    var price: Double
    var previous: Double
    var closes: [Double]
    var change: Double { price - previous }
    var percent: Double { previous == 0 ? 0 : change / previous * 100 }
}

enum YahooParse {
    /// A quote out of Yahoo's chart response (nil when it is an error or not the expected shape).
    static func parse(_ data: Data) -> Quote? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let chart = root["chart"] as? [String: Any], let result = (chart["result"] as? [[String: Any]])?.first,
              let meta = result["meta"] as? [String: Any], let price = JSONPath.number(meta["regularMarketPrice"]) else { return nil }
        let symbol = meta["symbol"] as? String ?? ""
        let name = (meta["longName"] as? String) ?? (meta["shortName"] as? String) ?? ""
        let previous = JSONPath.number(meta["chartPreviousClose"]) ?? JSONPath.number(meta["previousClose"]) ?? price
        let closes = (((result["indicators"] as? [String: Any])?["quote"] as? [[String: Any]])?.first?["close"] as? [Any])?.compactMap { JSONPath.number($0) } ?? []
        return Quote(symbol: symbol, name: name, price: price, previous: previous, closes: closes)
    }
}

enum StockLogic {
    /// The symbols in a typed list: upper case, only letters, digits and . ^ = -, no repeats, at most 12.
    static func symbols(_ text: String) -> [String] {
        var out: [String] = []
        for part in text.split(whereSeparator: { ", ;\n\t".contains($0) }) {
            let s = part.uppercased()
            guard !s.isEmpty, s.count <= 12, s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".^=-".contains($0)) }), !out.contains(s) else { continue }
            out.append(s)
        }
        return Array(out.prefix(12))
    }
    static func price(_ v: Double) -> String { String(format: "%.2f", v) }
    static func signed(_ v: Double) -> String { (v >= 0 ? "+" : "-") + String(format: "%.2f", abs(v)) }
    static func percent(_ v: Double) -> String { signed(v) + "%" }
}

/// Quotes for every symbol any stock tile wants, refreshed every few minutes, fetched off the main thread.
final class StockStore: ObservableObject {
    static let shared = StockStore()
    @Published private(set) var quotes: [String: Quote] = [:]
    @Published private(set) var failed: Set<String> = []
    private var wanted: Set<String> = []
    private var asked: [String: Date] = [:]
    private var timer: Timer?

    func want(_ symbols: [String]) {
        wanted.formUnion(symbols)
        for s in symbols { refresh(s, minAge: 120) }
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 240, repeats: true) { [weak self] _ in
                guard let self else { return }
                for s in self.wanted { self.refresh(s, minAge: 120) }
            }
        }
    }

    private func refresh(_ symbol: String, minAge: TimeInterval) {
        if let t = asked[symbol], Date().timeIntervalSince(t) < minAge { return }
        asked[symbol] = Date()
        guard let encoded = symbol.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(encoded)?range=1d&interval=5m") else { return }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            let q = data.flatMap { YahooParse.parse($0) }
            DispatchQueue.main.async {
                guard let self else { return }
                if let q { self.quotes[symbol] = q; self.failed.remove(symbol) } else { self.failed.insert(symbol) }
            }
        }.resume()
    }
}

/// A stock tile keeps its own symbols (in UserDefaults) and lets the owner change them in a popover.
private struct StockSymbolsEditor: View {
    let title: String
    let key: String
    let fallback: String
    let limit: Int
    @Binding var symbols: String
    @ViewState private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            TextField(fallback, text: $draft).textFieldStyle(.roundedBorder).onSubmit(apply)
            Text(limit == 1 ? "A ticker symbol, for example AAPL." : "Up to \(limit) ticker symbols, separated by commas.").font(.caption).foregroundStyle(.secondary)
            HStack { Spacer(); Button("Done") { apply() }.keyboardShortcut(.defaultAction) }
        }
        .padding(12).frame(width: 260)
        .onAppear { draft = symbols }
        .onDisappear(perform: apply)
    }

    private func apply() {
        let list = StockLogic.symbols(draft).prefix(limit)
        let text = list.isEmpty ? fallback : list.joined(separator: ", ")
        if text != symbols { symbols = text; UserDefaults.standard.set(text, forKey: key) }
        StockStore.shared.want(Array(list.isEmpty ? StockLogic.symbols(fallback) : Array(list)))
    }
}

private struct StockTileBase<Face: View>: View {
    let key: String
    let fallback: String
    let limit: Int
    let title: String
    @ViewBuilder var face: (CGSize, [String], StockStore) -> Face
    @Environment(\.dockEdge) var dockEdge
    @ObservedObject private var store = StockStore.shared
    @ViewState private var open = false
    @ViewState private var text: String = ""
    @ViewState private var loaded = false

    var body: some View {
        let current = loaded ? text : (UserDefaults.standard.string(forKey: key) ?? fallback)
        let list = Array(StockLogic.symbols(current).prefix(limit))
        DarkTile(active: open) { size in face(size, list, store) }
            .popTap($open)
            .onAppear { text = current; loaded = true; store.want(list) }
            .help("\(title): quotes from Yahoo Finance. Click to change the symbols")
            .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) {
                StockSymbolsEditor(title: title, key: key, fallback: fallback, limit: limit, symbols: Binding(get: { current }, set: { text = $0; loaded = true }))
            }
    }
}

private func stockColor(_ q: Quote) -> Color { q.change >= 0 ? Ink.green : Ink.red }

struct StockListTile: View {
    let compact: Bool
    var body: some View {
        StockTileBase(key: "data.stocks.list", fallback: "AAPL, MSFT, NVDA", limit: 3, title: "Stock list") { size, list, store in
            let h = size.height
            VStack(spacing: h * (compact ? 0.07 : 0.1)) {
                ForEach(list, id: \.self) { s in
                    let q = store.quotes[s]
                    HStack(spacing: 0) {
                        Text(s).font(.system(size: h * (compact ? 0.125 : 0.16), weight: .semibold)).foregroundStyle(Color.white.opacity(0.92)).lineLimit(1)
                            .frame(width: compact ? nil : h * 0.8, alignment: .leading)
                        if compact { Spacer(minLength: 2) }
                        if let q {
                            if !compact { Text(StockLogic.price(q.price)).font(.system(size: h * 0.16, weight: .medium)).monospacedDigit().foregroundStyle(Color.white.opacity(0.85)).lineLimit(1); Spacer(minLength: 2) }
                            Text(StockLogic.percent(q.percent)).font(.system(size: h * (compact ? 0.115 : 0.16), weight: .medium)).monospacedDigit().foregroundStyle(stockColor(q)).lineLimit(1).minimumScaleFactor(0.6)
                        } else {
                            if !compact { Spacer(minLength: 2) }
                            Text(store.failed.contains(s) ? "no data" : "–").font(.system(size: h * 0.14, weight: .medium)).foregroundStyle(Ink.faint)
                        }
                    }
                }
                if list.isEmpty { Text("no symbols").font(.system(size: h * 0.14)).foregroundStyle(Ink.faint) }
            }
            .padding(.horizontal, h * (compact ? 0.09 : 0.2))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct StockChartTile: View {
    let compact: Bool
    var body: some View {
        StockTileBase(key: "data.stocks.chart", fallback: "AAPL", limit: 1, title: "Stock chart") { size, list, store in
            let h = size.height, w = size.width
            let s = list.first ?? "AAPL"
            let q = store.quotes[s]
            let lo = q?.closes.min() ?? 0, hi = q?.closes.max() ?? 1
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    Text(s).font(.system(size: h * (compact ? 0.15 : 0.15), weight: .semibold)).foregroundStyle(Color.white.opacity(0.9)).lineLimit(1)
                    Spacer(minLength: 2)
                    if !compact, let q { Text(StockLogic.price(q.price)).font(.system(size: h * 0.16, weight: .medium)).monospacedDigit().foregroundStyle(.white).lineLimit(1) }
                }
                HStack {
                    Spacer(minLength: 0)
                    if let q { Text(StockLogic.percent(q.percent)).font(.system(size: h * 0.14, weight: .medium)).monospacedDigit().foregroundStyle(stockColor(q)) }
                    else { Text(store.failed.contains(s) ? "no data" : "–").font(.system(size: h * 0.14, weight: .medium)).foregroundStyle(Ink.faint) }
                }
                .padding(.top, compact ? 0 : h * 0.01)
                Spacer(minLength: 0)
                if let q, q.closes.count > 1 {
                    LineChart(values: q.closes, color: stockColor(q), lineWidth: max(1.5, h * 0.02), range: lo...hi)
                        .frame(height: h * (compact ? 0.34 : 0.34)).padding(.bottom, h * 0.05)
                } else {
                    LineChart(values: [], color: Ink.faint, lineWidth: max(1.5, h * 0.02)).frame(height: h * 0.3).padding(.bottom, h * 0.05)
                }
            }
            .padding(.horizontal, w > h * 1.5 ? h * 0.2 : h * 0.12).padding(.top, h * 0.1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct StockDetailTile: View {
    let compact: Bool
    var body: some View {
        StockTileBase(key: "data.stocks.detail", fallback: "AAPL", limit: 1, title: "Stock detail") { size, list, store in
            let h = size.height
            let s = list.first ?? "AAPL"
            let q = store.quotes[s]
            VStack(alignment: .leading, spacing: h * 0.03) {
                HStack(spacing: h * 0.06) {
                    Text(s).font(.system(size: h * 0.15, weight: .bold)).foregroundStyle(Color.white.opacity(0.92)).lineLimit(1)
                    if !compact, let q, !q.name.isEmpty { Text(q.name).font(.system(size: h * 0.14, weight: .medium)).foregroundStyle(Ink.grey).lineLimit(1).minimumScaleFactor(0.7) }
                }
                Text(q.map { StockLogic.price($0.price) } ?? (store.failed.contains(s) ? "no data" : "–")).font(rounded(h * (q == nil ? 0.22 : (compact ? 0.28 : 0.34)))).monospacedDigit()
                    .foregroundStyle(q == nil ? Ink.faint : .white).lineLimit(1).minimumScaleFactor(0.5)
                if let q {
                    Text(compact ? StockLogic.percent(q.percent) : "\(StockLogic.signed(q.change)) (\(StockLogic.percent(q.percent)))")
                        .font(.system(size: h * 0.15, weight: .semibold)).foregroundStyle(stockColor(q)).lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            .padding(.horizontal, h * (compact ? 0.12 : 0.22))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

// ═══ Tokens from this Mac's Claude Code logs ════════════════════════════════

struct TokenTotals: Equatable {
    var input = 0
    var output = 0
    var cacheRead = 0
    /// Input plus output (what was newly sent and written).
    var fresh: Int { input + output }
}

extension ISO8601DateFormatter {
    static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}

enum ClaudeUsage {
    struct Entry { var id: String; var date: Date; var totals: TokenTotals }

    /// One line of a log: the assistant message's id, its time and its token counts (nil for any other line).
    static func parse(line: Data) -> Entry? {
        guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let message = obj["message"] as? [String: Any], let usage = message["usage"] as? [String: Any],
              let stamp = obj["timestamp"] as? String else { return nil }
        let date = ISO8601DateFormatter.fractional.date(from: stamp) ?? ISO8601DateFormatter().date(from: stamp)
        guard let date else { return nil }
        let n = { (k: String) -> Int in (usage[k] as? NSNumber)?.intValue ?? 0 }
        let id = (message["id"] as? String) ?? (obj["uuid"] as? String) ?? stamp
        return Entry(id: id, date: date, totals: TokenTotals(input: n("input_tokens"), output: n("output_tokens"), cacheRead: n("cache_read_input_tokens")))
    }

    /// Keep an entry if it is recent enough. A message is logged more than once while it streams: keep the fullest.
    static func add(_ e: Entry, since: Date, into seen: inout [String: Entry]) {
        guard e.date >= since else { return }
        if let old = seen[e.id], old.totals.output >= e.totals.output { return }
        seen[e.id] = e
    }

    static func total(_ seen: [String: Entry]) -> TokenTotals {
        seen.values.reduce(into: TokenTotals()) { t, e in
            t.input += e.totals.input; t.output += e.totals.output; t.cacheRead += e.totals.cacheRead
        }
    }

    /// Everything logged under ~/.claude/projects since `since`. Reads files only; call it off the main thread.
    static func scan(since: Date) -> TokenTotals {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey], options: [.skipsHiddenFiles]) else { return TokenTotals() }
        var seen: [String: Entry] = [:]
        let needle = Data("\"output_tokens\"".utf8)
        for case let url as URL in walker where url.pathExtension == "jsonl" {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            if let m = values?.contentModificationDate, m < since { continue }
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { continue }
            for line in data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true) {
                let slice = Data(line)
                guard slice.range(of: needle) != nil, let e = parse(line: slice) else { continue }
                add(e, since: since, into: &seen)
            }
        }
        return total(seen)
    }
}

final class TokenStore: ObservableObject {
    static let shared = TokenStore()
    @Published private(set) var totals: TokenTotals?
    private var timer: Timer?
    private var busy = false

    func start() {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in self?.refresh() }
    }

    private func refresh() {
        guard !busy else { return }
        busy = true
        DispatchQueue.global(qos: .utility).async {
            let t = ClaudeUsage.scan(since: Date().addingTimeInterval(-7 * 86400))
            DispatchQueue.main.async { self.totals = t; self.busy = false }
        }
    }
}

struct TokensTile: View {
    let compact: Bool
    @ObservedObject private var store = TokenStore.shared

    var body: some View {
        let t = store.totals
        DarkTile { size in
            BigNumberFace(size: size, compact: compact, number: t.map { MetricFormat.compact(Double($0.fresh)) } ?? "–", caption: "tokens · last 7d",
                          extra: t.map { "cache in " + MetricFormat.compact(Double($0.cacheRead)) }, brand: .burst)
        }
        .onAppear { store.start() }
        .help(t.map { "From this Mac's Claude Code logs, last 7 days: \($0.input) input + \($0.output) output tokens, \($0.cacheRead) read from cache. Nothing leaves this Mac." } ?? "Reading this Mac's Claude Code logs")
    }
}

// ═══ GitHub contributions ═══════════════════════════════════════════════════

struct GHDay: Equatable {
    var date: String   // yyyy-mm-dd
    var count: Int
    var level: Int     // 0 (none) to 4
}

enum GitHubParse {
    /// The day cells of GitHub's public contributions page, oldest first.
    static func parse(_ html: String) -> [GHDay] {
        var counts: [String: Int] = [:]
        if let re = try? NSRegularExpression(pattern: #"<tool-tip[^>]*\bfor="([^"]+)"[^>]*>\s*([^<]*?)\s*</tool-tip>"#) {
            let ns = html as NSString
            for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
                let id = ns.substring(with: m.range(at: 1)), text = ns.substring(with: m.range(at: 2))
                if let n = text.split(separator: " ").first.flatMap({ Int($0) }) { counts[id] = n } else { counts[id] = 0 }
            }
        }
        var days: [GHDay] = []
        if let re = try? NSRegularExpression(pattern: #"<td\b[^>]*>"#) {
            let ns = html as NSString
            for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
                let tag = ns.substring(with: m.range)
                guard tag.contains("ContributionCalendar-day"), let date = attr("data-date", in: tag) else { continue }
                let level = attr("data-level", in: tag).flatMap { Int($0) } ?? 0
                let count = attr("id", in: tag).flatMap { counts[$0] } ?? 0
                days.append(GHDay(date: date, count: count, level: min(4, max(0, level))))
            }
        }
        return days.sorted { $0.date < $1.date }
    }

    private static func attr(_ name: String, in tag: String) -> String? {
        guard let r = tag.range(of: "\(name)=\"") else { return nil }
        let rest = tag[r.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }
}

enum GitHubLogic {
    /// Contributions today (the newest day), in the last 7 days, and the run of days in a row with at least one
    /// (an empty today does not break it).
    static func stats(_ days: [GHDay]) -> (today: Int, week: Int, streak: Int) {
        guard let last = days.last else { return (0, 0, 0) }
        let week = days.suffix(7).reduce(0) { $0 + $1.count }
        var i = days.count - 1
        if last.count == 0 { i -= 1 }
        var streak = 0
        while i >= 0, days[i].count > 0 { streak += 1; i -= 1 }
        return (last.count, week, streak)
    }
}

final class GitHubStore: ObservableObject {
    static let shared = GitHubStore()
    @Published private(set) var days: [GHDay] = []
    @Published private(set) var failed = false
    @Published private(set) var loaded = false
    private var user = ""
    private var timer: Timer?
    private var fetchedAt = Date.distantPast

    func want(_ name: String) {
        let u = name.trimmingCharacters(in: .whitespaces)
        if u != user { user = u; days = []; failed = false; loaded = false; fetchedAt = .distantPast }
        if Date().timeIntervalSince(fetchedAt) > 300 { fetch() }
        if timer == nil { timer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in self?.fetch() } }
    }

    private func fetch() {
        let name = user
        guard !name.isEmpty, name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
              let url = URL(string: "https://github.com/users/\(name)/contributions") else { failed = true; loaded = true; return }
        fetchedAt = Date()
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            let parsed = data.flatMap { String(data: $0, encoding: .utf8) }.map { GitHubParse.parse($0) } ?? []
            DispatchQueue.main.async {
                guard let self, self.user == name else { return }
                self.loaded = true
                if parsed.isEmpty { self.failed = true } else { self.days = parsed; self.failed = false }
            }
        }.resume()
    }
}

struct GitHubTile: View {
    let compact: Bool
    @Environment(\.dockEdge) var dockEdge
    @ObservedObject private var store = GitHubStore.shared
    @ViewState private var open = false
    @ViewState private var draft = ""
    @ViewState private var user = UserDefaults.standard.string(forKey: GitHubTile.key) ?? "NamanGuggilam"
    private static let key = "data.github.user"

    private static let levels: [Color] = [
        Color.white.opacity(0.16), Color(red: 0.16, green: 0.45, blue: 0.27), Color(red: 0.2, green: 0.62, blue: 0.33),
        Color(red: 0.28, green: 0.78, blue: 0.4), Color(red: 0.4, green: 0.92, blue: 0.5),
    ]

    var body: some View {
        let stats = GitHubLogic.stats(store.days)
        DarkTile(active: open) { size in
            let h = size.height
            if compact {
                VStack(alignment: .leading, spacing: h * 0.02) {
                    HStack(alignment: .firstTextBaseline, spacing: h * 0.05) {
                        Text(store.days.isEmpty ? "–" : "\(stats.today)").font(rounded(h * 0.26)).foregroundStyle(.white)
                        Text("today").font(.system(size: h * 0.12, weight: .medium)).foregroundStyle(Ink.grey)
                    }
                    Text(store.failed ? "no data" : (store.days.isEmpty ? " " : "\(stats.week) week · 🔥 \(stats.streak)")).font(.system(size: h * 0.11, weight: .medium)).foregroundStyle(Ink.grey).lineLimit(1).minimumScaleFactor(0.6)
                    Spacer(minLength: h * 0.02)
                    dots(rows: 3, cols: 7)
                }
                .padding(h * 0.1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                VStack(alignment: .leading, spacing: h * 0.08) {
                    if store.failed { Text("no data for \(user)").font(.system(size: h * 0.13, weight: .semibold)).foregroundStyle(Ink.grey).lineLimit(1) }
                    else {
                        HStack(spacing: h * 0.1) {
                            stat(store.days.isEmpty ? "–" : "\(stats.today)", "today", h)
                            stat(store.days.isEmpty ? "–" : "\(stats.week)", "week", h)
                            HStack(spacing: h * 0.03) {
                                Text("🔥").font(.system(size: h * 0.13))
                                stat(store.days.isEmpty ? "–" : "\(stats.streak)", "streak", h)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    dots(rows: 4, cols: 15)
                }
                .padding(.horizontal, h * 0.1).padding(.top, h * 0.1).padding(.bottom, h * 0.1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .popTap($open) { draft = user }
        .onAppear { store.want(user) }
        .help(store.failed ? "GitHub contributions for \(user): no data. Click to change the user" : "GitHub contributions for \(user). Click to change the user")
        .popover(isPresented: $open, arrowEdge: dockEdge.popoverEdge) {
            VStack(alignment: .leading, spacing: 8) {
                Text("GitHub contributions").font(.headline)
                TextField("GitHub username", text: $draft).textFieldStyle(.roundedBorder).onSubmit(apply)
                Text("Read from the public contributions page. Nothing to sign in to.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack { Spacer(); Button("Done") { apply() }.keyboardShortcut(.defaultAction) }
            }
            .padding(12).frame(width: 260)
            .onDisappear(perform: apply)
        }
    }

    private func apply() {
        let t = draft.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t != user else { return }
        user = t
        UserDefaults.standard.set(t, forKey: GitHubTile.key)
        store.want(t)
    }

    private func stat(_ number: String, _ word: String, _ h: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: h * 0.03) {
            Text(number).font(.system(size: h * 0.125, weight: .bold)).foregroundStyle(.white)
            Text(word).font(.system(size: h * 0.11, weight: .medium)).foregroundStyle(Ink.grey)
        }
        .lineLimit(1).fixedSize()
    }

    /// The newest `rows × cols` days as dots, in columns of `rows`, oldest first (so the newest is bottom right).
    private func dots(rows: Int, cols: Int) -> some View {
        let recent = Array(store.days.suffix(rows * cols))
        let pad = rows * cols - recent.count
        return Canvas { ctx, size in
            let cell = min(size.width / CGFloat(cols), size.height / CGFloat(rows))
            let d = cell * 0.78
            let ox = (size.width - cell * CGFloat(cols)) / 2, oy = (size.height - cell * CGFloat(rows)) / 2
            for slot in 0..<(rows * cols) {
                let level = slot < pad ? 0 : recent[slot - pad].level
                let col = slot / rows, row = slot % rows
                let rect = CGRect(x: ox + CGFloat(col) * cell + (cell - d) / 2, y: oy + CGFloat(row) * cell + (cell - d) / 2, width: d, height: d)
                ctx.fill(Path(ellipseIn: rect), with: .color(GitHubTile.levels[level]))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
