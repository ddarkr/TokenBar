import SwiftUI
import TokenBarCore

/// Equal calendar intervals across the selected activity range. Keep empty
/// intervals on the time axis and cap the number of points at popover scale.
struct UsageTrend {
    struct Amount {
        var tokens: Int64 = 0
        var cost: Double = 0

        mutating func add(_ other: Amount) {
            tokens = tokens.saturatingAdding(other.tokens)
            cost += other.cost
        }

        func magnitude(_ metric: ChartMetric) -> Double {
            metric == .tokens ? Double(tokens) : cost
        }

        func display(_ metric: ChartMetric) -> String {
            metric == .tokens
                ? Format.tokens(tokens: tokens, cost: cost)
                : Format.money(tokens: tokens, cost: cost)
        }
    }

    struct Series {
        let client: String?
        let values: [Amount]
        var label: String { client.map(ClientRegistry.shortName) ?? "Other".localized }
    }

    let series: [Series]
    let metric: ChartMetric
    let firstDay: Int
    let lastDay: Int
    let interval: Int
    let count: Int

    init(payload: UsagePayload, clientIds: [String], range: DateRange, metric: ChartMetric) {
        self.metric = metric
        let start = ISODay(range.start)?.number
        let end = ISODay(range.end)?.number
        firstDay = start ?? 0
        lastDay = end ?? 0
        let span = start == nil || end == nil ? 0 : max(0, lastDay - firstDay + 1)
        let maxPoints = 90
        let daysPerWeek = 7
        let weeks = (span + daysPerWeek - 1) / daysPerWeek
        interval = span <= maxPoints ? 1 : daysPerWeek * ((weeks + maxPoints - 1) / maxPoints)
        count = (span + interval - 1) / interval
        guard count > 0, !clientIds.isEmpty else {
            series = []
            return
        }

        let allowed = Set(clientIds)
        let empty = Array(repeating: Amount(), count: count)
        var totals: [String: Amount] = [:]
        var points: [String: [Amount]] = [:]
        for day in payload.contributions {
            guard let date = ISODay(day.date)?.number, date >= firstDay, date <= lastDay else { continue }
            let index = (date - firstDay) / interval
            for row in day.clients where allowed.contains(row.client) {
                let amount = Amount(tokens: row.tokens.total, cost: row.cost)
                totals[row.client, default: Amount()].add(amount)
                points[row.client, default: empty][index].add(amount)
            }
        }

        let ranked = totals.filter { $0.value.magnitude(metric) > 0 }.sorted {
            let lhs = $0.value.magnitude(metric), rhs = $1.value.magnitude(metric)
            return lhs == rhs ? $0.key < $1.key : lhs > rhs
        }
        let named = ranked.count > 3 ? 2 : ranked.count
        var lines = ranked.prefix(named).map { Series(client: $0.key, values: points[$0.key] ?? empty) }
        if ranked.count > named {
            var other = empty
            for (client, _) in ranked.dropFirst(named) {
                for (index, amount) in (points[client] ?? empty).enumerated() {
                    other[index].add(amount)
                }
            }
            lines.append(Series(client: nil, values: other))
        }
        series = lines
    }

    func dates(_ index: Int) -> String {
        let from = firstDay + index * interval
        let to = min(lastDay, from + interval - 1)
        let start = ISODay(number: from).iso
        return from == to ? start : start + " – " + ISODay(number: to).iso
    }
}

struct UsageTrendChart: View {
    let trend: UsageTrend
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @State private var hovered: Int?

    private var palette: [Color] {
        scheme == .dark
            ? [Color(hex: "#70EAD3"), Color(hex: "#8CBBFF"), Color(hex: "#D0D1DE")]
            : [Color(hex: "#00796B"), Color(hex: "#3267C7"), Color(hex: "#676777")]
    }

    var body: some View {
        if trend.series.isEmpty {
            Text(trend.metric == .tokens ? "No token counts in this range." : "No cost data in this range.")
                .font(NativeDesign.bodyFont)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 120)
        } else {
            VStack(spacing: 8) {
                plot
                axis
                HStack(spacing: 14) {
                    ForEach(trend.series.indices, id: \.self) { index in
                        label(index)
                    }
                    Spacer(minLength: 0)
                    Text(intervalLabel)
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.top, 5)
            }
            .font(NativeDesign.detailFont)
            .foregroundStyle(.secondary)
        }
    }

    private var intervalLabel: String {
        switch trend.interval {
        case 1: "Daily".localized
        case 7: "Weekly".localized
        default: "%lld weeks".localized(trend.interval / 7)
        }
    }

    private func label(_ index: Int) -> some View {
        let name = trend.series[index].label
        return HStack(spacing: 5) {
            if differentiate {
                Path { p in
                    p.move(to: CGPoint(x: 0, y: 3))
                    p.addLine(to: CGPoint(x: 18, y: 3))
                }
                .stroke(palette[index], style: stroke(index))
                .frame(width: 18, height: 6)
            } else {
                Circle().fill(palette[index]).frame(width: 7, height: 7)
            }
            Text(name).lineLimit(1).help(name)
        }
    }

    private func stroke(_ index: Int) -> StrokeStyle {
        let dash: [CGFloat] = !differentiate || index == 0 ? [] : (index == 1 ? [5, 3] : [1, 3])
        return StrokeStyle(lineWidth: index == 0 ? 2 : 1.5, lineCap: .round, lineJoin: .round, dash: dash)
    }

    private var plot: some View {
        let colors = palette
        let styles = trend.series.indices.map(stroke)
        let data = trend.series.map { $0.values.map { $0.magnitude(trend.metric) } }
        let peak = data.compactMap { $0.max() }.max() ?? 1
        let selected = hovered.flatMap { (0..<trend.count).contains($0) ? $0 : nil }
        return GeometryReader { geo in
            let step = (geo.size.width - 8) / CGFloat(max(1, trend.count - 1))
            Canvas { context, size in
                let bottom = size.height - 5
                for row in 0...3 {
                    let y = bottom - (bottom - 6) * CGFloat(row) / 3
                    var guide = Path()
                    guide.move(to: CGPoint(x: 0, y: y))
                    guide.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(guide, with: .color(.secondary.opacity(0.25)),
                                   style: StrokeStyle(lineWidth: 0.75, dash: row == 0 ? [] : [3, 4]))
                }
                if let selected {
                    let x = 4 + CGFloat(selected) * step
                    context.fill(Path(CGRect(x: x, y: 0, width: 1, height: bottom)),
                                 with: .color(.secondary.opacity(0.5)))
                }
                for (index, line) in data.enumerated().reversed() {
                    let points = line.enumerated().map { i, value in
                        CGPoint(x: 4 + CGFloat(i) * step, y: bottom - (bottom - 6) * CGFloat(value / peak))
                    }
                    guard let first = points.first, let last = points.last else { continue }
                    var curve = Path()
                    curve.move(to: first)
                    for (a, b) in zip(points, points.dropFirst()) {
                        let mid = (a.x + b.x) / 2
                        curve.addCurve(to: b, control1: CGPoint(x: mid, y: a.y), control2: CGPoint(x: mid, y: b.y))
                    }
                    var fill = curve
                    fill.addLine(to: CGPoint(x: last.x, y: bottom))
                    fill.addLine(to: CGPoint(x: first.x, y: bottom))
                    fill.closeSubpath()
                    let color = colors[index]
                    context.fill(fill, with: .linearGradient(
                        Gradient(colors: [color.opacity(0.38), color.opacity(0.03)]),
                        startPoint: .zero, endPoint: CGPoint(x: 0, y: bottom)))
                    context.stroke(curve, with: .color(color), style: styles[index])
                    let point = selected.map { points[$0] } ?? last
                    context.fill(Path(ellipseIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)),
                                 with: .color(color))
                }
            }
            .overlay(alignment: (selected ?? 0) < trend.count / 2 ? .topTrailing : .topLeading) {
                if let selected {
                    tooltip(selected)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case let .active(p) = phase, step > 0 {
                    hovered = min(trend.count - 1, max(0, Int(((p.x - 4) / step).rounded())))
                } else {
                    hovered = nil
                }
            }
        }
        .frame(height: UsageChartGeometry.chartHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Usage trend")
        .accessibilityValue(description(selected ?? (trend.count - 1)))
        .accessibilityAdjustableAction { direction in
            let index = selected ?? (trend.count - 1)
            hovered = max(0, min(trend.count - 1, index + (direction == .increment ? 1 : -1)))
        }
    }

    private func description(_ index: Int) -> String {
        ([trend.dates(index)] + trend.series.map {
            $0.label + " " + $0.values[index].display(trend.metric)
        }).joined(separator: ", ")
    }

    private func tooltip(_ index: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(trend.dates(index)).fontWeight(.semibold)
            ForEach(trend.series.indices, id: \.self) { i in
                HStack {
                    label(i)
                    Spacer()
                    Text(trend.series[i].values[index].display(trend.metric)).monospacedDigit()
                }
            }
        }
        .foregroundStyle(.primary)
        .padding(9)
        .frame(width: 200)
        .tooltipSurface()
        .allowsHitTesting(false)
    }

    private var axis: some View {
        let ticks = min(5, trend.count)
        let spansYears = trend.lastDay - trend.firstDay > 365
        return HStack(spacing: 0) {
            ForEach(0..<ticks, id: \.self) { tick in
                let i = Int((Double(tick * (trend.count - 1)) / Double(max(1, ticks - 1))).rounded())
                let date = ISODay(number: trend.firstDay + i * trend.interval).iso
                if tick != 0 { Spacer(minLength: 0) }
                Text(spansYears ? Format.monthYear(String(date.prefix(7))) : Format.monthDay(date))
                    .lineLimit(1)
            }
            if ticks == 1 { Spacer() }
        }
    }
}
