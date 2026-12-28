import SwiftUI
import TokenBarCore

private struct UsageBreakdownRow: View {
    let label: String
    let amount: UsageTrend.Amount
    let total: UsageTrend.Amount
    let metric: ChartMetric
    let color: Color
    let full: Bool

    var body: some View {
        let magnitude = amount.magnitude(metric)
        let sum = total.magnitude(metric)
        let fraction = sum > 0 ? magnitude / sum : 0
        let share = fraction < 0.01 ? "<1%" : fraction.formatted(.percent.precision(.fractionLength(0)))
        return HStack(alignment: .firstTextBaseline, spacing: 9) {
            RoundedRectangle(cornerRadius: 3)
                .fill(color)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(label)
                .lineLimit(full ? nil : 1)
                .fixedSize(horizontal: false, vertical: true)
                .help(label)
            Spacer(minLength: 0)
            Text(magnitude > 0 ? share : "—")
                .font(NativeDesign.detailFont.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(amount.chartLabel(metric))
                .fixedSize()
                .fontWeight(.semibold)
                .monospacedDigit()
                .frame(minWidth: 62, alignment: .trailing)
        }
        .font(NativeDesign.bodyFont)
        .frame(minHeight: full ? 31 : 24)
        .accessibilityElement(children: .combine)
    }
}

/// DayBars owns the date anchor, client filtering, model grouping and empty days.
/// Derive every visible value from the same suffix of that calendar window.
struct BarsWindow {
    static let lengths = [7, 14, DayBars.window]

    static func validLength(_ length: Int) -> Int {
        lengths.contains(length) ? length : DayBars.window
    }

    let days: [DayBar]
    let metric: ChartMetric
    let total: UsageTrend.Amount
    let ranked: [DaySegment]
    let colorIndices: [String: Int]
    let scale: Double

    init(days: [DayBar], length: Int, metric: ChartMetric) {
        let count = Self.validLength(length)
        let slice = count >= days.count ? days : Array(days.suffix(count))
        self.days = slice
        self.metric = metric
        total = slice.reduce(into: UsageTrend.Amount()) { $0.add($1.amount) }
        // Color order stays fixed across date ranges, metrics and day inspection.
        let palette = DayBars.legend(bars: days, metric: .tokens)
        colorIndices = Dictionary(uniqueKeysWithValues: palette.enumerated().map { ($1.key, $0) })
        ranked = slice.count == days.count && metric == .tokens
            ? palette : DayBars.legend(bars: slice, metric: metric)
        let peak = slice.lazy.map { $0.amount.magnitude(metric) }.max() ?? 0
        scale = Self.scaleCeiling(peak)
    }

    static func scaleCeiling(_ peak: Double) -> Double {
        guard peak > 0, peak.isFinite else { return 1 }
        let base = pow(10.0, floor(log10(peak)))
        let steps = [1.0, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10]
        return steps.lazy.map { $0 * base }.first { $0 >= peak } ?? peak
    }

    func detail(_ index: Int?) -> (rows: [DaySegment], amount: UsageTrend.Amount, date: String?) {
        guard let index, days.indices.contains(index) else { return (ranked, total, nil) }
        let day = days[index]
        return (DayBars.legend(bars: [day], metric: metric), day.amount, day.date)
    }
}

private extension DayBar {
    var amount: UsageTrend.Amount { UsageTrend.Amount(tokens: totalTokens, cost: totalCost) }
}

private extension DaySegment {
    var amount: UsageTrend.Amount { UsageTrend.Amount(tokens: tokens, cost: cost) }
}

struct UsageBarsChart: View {
    let window: BarsWindow
    @Binding var stackBy: String
    @State private var hovered: Int?
    @State private var expanded: Selection?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    private enum Selection: Hashable, Identifiable {
        case range, day(Int)
        var id: Self { self }
        var index: Int? {
            if case let .day(i) = self { return i }
            return nil
        }
    }

    private var palette: [Color] {
        let hex = scheme == .dark
            ? ["#70E6CF", "#88B9FF", "#B2A0FF", "#FFB47F", "#F88CA5", "#79D5F4", "#E7D77F", "#8AC79F"]
            : ["#0B9585", "#437AD7", "#9371D5", "#DA753A", "#CA4777", "#2189AE", "#AE8C21", "#458C63"]
        return hex.map { Color(hex: $0) }
    }

    var body: some View {
        let colors = palette
        let detail = window.detail(hovered)
        let previewRows = max(1, min(4, window.ranked.count))
        VStack(spacing: 12) {
            plot(colors: colors)
            VStack(spacing: 2) {
                HStack {
                    if let date = detail.date {
                        Text(Format.monthDay(date))
                        Text(detail.amount.chartLabel(window.metric)).monospacedDigit()
                        Spacer()
                        Text(countLabel(detail.rows.count))
                            .font(NativeDesign.detailFont)
                            .foregroundStyle(.secondary)
                    } else {
                        groupingMenu
                        Spacer()
                        if !detail.rows.isEmpty {
                            Button { expanded = .range } label: {
                                HStack(spacing: 3) {
                                    Text("All %lld".localized(detail.rows.count))
                                    Image(systemName: "chevron.right").imageScale(.small)
                                }
                                .font(NativeDesign.detailFont.weight(.medium))
                                .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: 24)
                .font(NativeDesign.bodyFont.weight(.semibold))
                // Reserve the range preview height so the scroll position cannot move on hover.
                VStack(spacing: 0) {
                    if detail.rows.isEmpty {
                        Text((detail.date == nil ? "No usage in this range" : "No usage this day").localized)
                            .font(NativeDesign.detailFont)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(detail.rows.prefix(previewRows), id: \.key) { segment in
                        row(segment, total: detail.amount, colors: colors, full: false)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: CGFloat(previewRows) * 24, alignment: .topLeading)
            }
        }
        .popover(item: $expanded) { selection in
            breakdown(selection, colors: colors)
        }
        .onChange(of: window.days.count) { hovered = nil }
        .onDisappear { hovered = nil }
    }

    private var groupingMenu: some View {
        Menu {
            Picker("Group by", selection: $stackBy) {
                Text("Model").tag(StackBy.model.rawValue)
                Text("Agent").tag(StackBy.agent.rawValue)
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Text((stackBy == StackBy.agent.rawValue ? "By agent" : "By model").localized)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func countLabel(_ n: Int) -> String {
        let agent = stackBy == StackBy.agent.rawValue
        let key = agent ? (n == 1 ? "%lld agent" : "%lld agents") : (n == 1 ? "%lld model" : "%lld models")
        return key.localized(n)
    }

    private func color(_ segment: DaySegment, _ colors: [Color]) -> Color {
        let index = window.colorIndices[segment.key] ?? colors.count
        return colors.indices.contains(index) ? colors[index] : Color(hex: segment.color)
    }

    private func row(_ segment: DaySegment, total: UsageTrend.Amount, colors: [Color], full: Bool) -> some View {
        UsageBreakdownRow(label: segment.label, amount: segment.amount, total: total,
                          metric: window.metric, color: color(segment, colors), full: full)
    }

    private func breakdown(_ selection: Selection, colors: [Color]) -> some View {
        let detail = window.detail(selection.index)
        let range = [window.days.first?.date, window.days.last?.date].compactMap { $0 }.joined(separator: " – ")
        let other: ChartMetric = window.metric == .tokens ? .cost : .tokens
        return VStack(alignment: .leading, spacing: 8) {
            Text(detail.date ?? range).font(NativeDesign.sectionFont)
            HStack {
                Text("%@ tokens".localized(detail.amount.chartLabel(.tokens)))
                Spacer()
                Text(detail.amount.chartLabel(.cost))
            }
            .font(NativeDesign.bodyFont.monospacedDigit())
            .foregroundStyle(.secondary)
            Divider()
            if detail.rows.isEmpty {
                Text("No usage this day").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(detail.rows, id: \.key) { segment in
                            row(segment, total: detail.amount, colors: colors, full: true)
                                .help(other == .cost ? segment.amount.chartLabel(.cost)
                                    : "%@ tokens".localized(segment.amount.chartLabel(.tokens)))
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 280)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding()
        .frame(width: 330)
    }

    private func plot(colors: [Color]) -> some View {
        let ticks = window.scale == 1 && window.metric == .tokens ? 1
            : (window.scale.truncatingRemainder(dividingBy: 3) == 0 ? 3 : 2)
        return HStack(alignment: .top, spacing: 6) {
            VStack(spacing: 8) {
                GeometryReader { geo in
                    let count = window.days.count
                    let gap = UsageChartGeometry.gap
                    let width = (geo.size.width + gap) / CGFloat(max(1, count)) - gap
                    canvas(width: width, colors: colors, ticks: ticks)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case let .active(point):
                                hovered = UsageChartGeometry.barIndex(atX: point.x, barWidth: width, count: count)
                            case .ended:
                                hovered = nil
                            }
                        }
                        .onTapGesture { point in
                            if let index = UsageChartGeometry.barIndex(atX: point.x, barWidth: width, count: count) {
                                expanded = .day(index)
                            }
                        }
                }
                .frame(height: UsageChartGeometry.chartHeight)
                HStack(spacing: 0) {
                    let intervals = window.days.count == 7 ? 3 : 4
                    if !window.days.isEmpty {
                        ForEach(0...intervals, id: \.self) { i in
                            if i != 0 { Spacer(minLength: 1) }
                            let index = Int((Double(i * (window.days.count - 1)) / Double(intervals)).rounded())
                            Text(Format.monthDay(window.days[index].date)).lineLimit(1)
                        }
                    }
                }
            }
            VStack(alignment: .trailing, spacing: 0) {
                ForEach(0...ticks, id: \.self) { tick in
                    if tick != 0 { Spacer(minLength: 0) }
                    let value = window.scale * Double(ticks - tick) / Double(ticks)
                    Text(scaleLabel(value)).lineLimit(1)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .frame(height: UsageChartGeometry.chartHeight + 14)
            .offset(y: -7)
        }
        .font(NativeDesign.detailFont)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bars")
        .accessibilityValue(accessibleDay)
        .accessibilityAdjustableAction { direction in
            guard !window.days.isEmpty else { return }
            let index = hovered ?? (window.days.count - 1)
            hovered = min(window.days.count - 1, max(0, index + (direction == .increment ? 1 : -1)))
        }
        .accessibilityAction {
            if !window.days.isEmpty { expanded = .day(hovered ?? (window.days.count - 1)) }
        }
        .accessibilityAction(named: Text("Range")) { hovered = nil }
    }

    private var accessibleDay: String {
        let detail = window.detail(hovered ?? window.days.count - 1)
        return ([detail.date ?? "", detail.amount.chartLabel(window.metric)] + detail.rows.map {
            $0.label + " " + $0.amount.chartLabel(window.metric)
        }).joined(separator: ", ")
    }

    private func scaleLabel(_ value: Double) -> String {
        if window.metric == .cost {
            if value == 0 { return "$0" }
            return "$" + value.formatted(.number.precision(.significantDigits(1...3)))
        }
        return value >= Double(Int64.max) ? Format.compactTokens(Int64.max) : Format.compactTokens(Int64(value.rounded()))
    }

    private func canvas(width: CGFloat, colors: [Color], ticks: Int) -> some View {
        Canvas { context, size in
            guard width > 0 else { return }
            let bottom = size.height - 1
            for tick in 0...ticks {
                let y = bottom * CGFloat(tick) / CGFloat(ticks)
                var guide = Path()
                guide.move(to: CGPoint(x: 0, y: y))
                guide.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(guide, with: .color(.secondary.opacity(0.28)),
                               style: StrokeStyle(lineWidth: 0.75, dash: tick == ticks ? [] : [3, 4]))
            }
            for (index, day) in window.days.enumerated() {
                let selected = hovered == index
                let frame = UsageChartGeometry.barFrame(index: index, barWidth: width)
                let inset = width > 14 ? width * 0.13 : 0
                let x = frame.minX + inset
                let w = width - 2 * inset
                if selected {
                    context.fill(Path(roundedRect: frame, cornerRadius: 4), with: .color(.primary.opacity(0.08)))
                }
                let total = day.amount.magnitude(window.metric)
                guard total > 0 else {
                    let base = CGRect(x: x, y: bottom - 2, width: w, height: 2)
                    context.fill(Path(roundedRect: base, cornerRadius: 1), with: .color(.secondary.opacity(0.35)))
                    continue
                }
                let height = max(1, bottom * CGFloat(total / window.scale))
                let rect = CGRect(x: x, y: bottom - height, width: w, height: height)
                let outline = Path(roundedRect: rect, cornerRadius: min(3, height / 2))
                // Clip once per stack so adjacent segments share a flat, gapless edge.
                var bar = context
                bar.clip(to: outline)
                bar.opacity = hovered == nil || selected ? 1 : 0.52
                var y = bottom
                for segment in day.segments {
                    let h = height * CGFloat(segment.amount.magnitude(window.metric) / total)
                    guard h > 0 else { continue }
                    y -= h
                    let path = Path(CGRect(x: x, y: y, width: w, height: h))
                    bar.fill(path, with: .color(color(segment, colors)))
                    if differentiate { bar.stroke(path, with: .color(.primary.opacity(0.55)), lineWidth: 0.5) }
                }
                if selected { context.stroke(outline, with: .color(.primary), lineWidth: 1) }
            }
        }
    }
}
