import SwiftUI
import TokenBarCore

/// Pure chart geometry shared by canvas, hover hit math, and selftests.
/// Kept outside `UsageChartCard` so tests do not hit View MainActor isolation.
enum UsageChartGeometry {
    static let chartHeight: CGFloat = 150
    static let gap: CGFloat = 3

    static func barFrame(index: Int, barWidth: CGFloat) -> CGRect {
        CGRect(
            x: CGFloat(index) * (barWidth + gap),
            y: 0,
            width: barWidth,
            height: chartHeight)
    }

    /// Floor-division hit index (pre-change). Gap pixels attach to the left
    /// bar; points past the last stride are out of range.
    static func barIndex(atX x: CGFloat, barWidth: CGFloat, count: Int) -> Int? {
        guard count > 0, barWidth > 0, x >= 0 else { return nil }
        let stride = barWidth + gap
        let index = Int(x / stride)
        return (0..<count).contains(index) ? index : nil
    }
}

/// Picker order is also the ⌘G cycle. Keep the old raw values and fallback
/// so a saved chart remains selected when upgrading.
enum ChartView: String, CaseIterable {
    case trend
    case bars = "2d"
    case heatmap = "heat"
    case threeD = "3d"

    static let initial = ChartView.trend

    init(raw: String) {
        self = ChartView(rawValue: raw) ?? .bars
    }

    var label: String {
        switch self {
        case .trend: "Usage trend"
        case .bars: "Bars"
        case .heatmap: "Heatmap"
        case .threeD: "3D"
        }
    }

    var next: ChartView {
        let index = Self.allCases.firstIndex(of: self)!
        return Self.allCases[(index + 1) % Self.allCases.count]
    }
}

struct UsageChartCard: View {
    let payload: UsagePayload
    /// Clients included in the stack (the active tab's slice).
    let clientIds: [String]
    let stats: UsageStats
    let colors: ModelColorMap
    /// Dashboard year filter; nil (all time) falls back to the current year
    /// for the 3D grid, which is inherently single-year.
    var year: String?

    @AppStorage("tokenbar.chart.stackBy") private var stackByRaw = StackBy.model.rawValue
    @AppStorage("tokenbar.chart.metric") private var metricRaw = ChartMetric.tokens.rawValue
    @AppStorage("tokenbar.chart.view") private var chartViewRaw = ChartView.initial.rawValue
    @State private var showsTotals = false

    private static let legendMax = 12

    private var stackBy: StackBy { StackBy(rawValue: stackByRaw) ?? .model }
    private var metric: ChartMetric { ChartMetric(rawValue: metricRaw) ?? .tokens }

    private var bars: [DayBar] {
        DayBars.build(
            payload: payload, clientIds: clientIds, stackBy: stackBy,
            colors: colors, rangeEnd: stats.dateRange.end, year: year, today: Format.todayKey())
    }

    private var chartView: ChartView { ChartView(raw: chartViewRaw) }
    private var is3D: Bool { chartView == .threeD }
    private var isHeatmap: Bool { chartView == .heatmap }

    /// Dashboard year filter, falling back to the current year — shared
    /// verbatim by the 3D grid and the heatmap so they read identical data
    /// (FLAT-HEATMAP invariant 2).
    private var gridYear: String { year ?? String(Format.todayKey().prefix(4)) }

    var body: some View {
        if chartView == .trend {
            trend
        } else {
            historicalChart
        }
    }

    private var trend: some View {
        let data = UsageTrend(payload: payload, clientIds: clientIds, range: stats.dateRange, metric: metric)
        let amount = UsageTrend.Amount(tokens: stats.totalTokens, cost: stats.totalCost)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(year ?? "All time".localized)
                    .font(NativeDesign.sectionFont)
                Spacer()
                metricPicker
                chartMenu
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Button {
                    showsTotals.toggle()
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(amount.display(metric))
                            .font(.system(size: 34, weight: .semibold).monospacedDigit())
                        if metric == .tokens {
                            Text("Tokens")
                                .font(NativeDesign.sectionFont)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
                .help("Total")
                .popover(isPresented: $showsTotals) {
                    TokenUsageRow(stats: stats).frame(width: 340).padding()
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                Text("%lld active days".localized(stats.activeDays))
                    .font(NativeDesign.detailFont)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            UsageTrendChart(trend: data)
                .panelCrossfade(metricRaw)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
    }

    private var historicalChart: some View {
        let bars = chartView == .bars ? self.bars : []
        let legend = chartView == .bars ? DayBars.legend(bars: bars, metric: metric) : []
        return UsageChartTooltipLayer { showsTooltip in
            DashCard(
                "Token Usage",
                subtitle: (is3D || isHeatmap)
                    ? "Full year"
                    : (stackBy == .model ? "Stacked by model" : "Stacked by agent"),
                trailing: { chartMenu }
            ) {
                togglesRow
                TokenUsageRow(stats: stats)
                if is3D {
                    // Year grid over the same client slice; sized to match the 2D
                    // legend + chart + axis block so the card doesn't jump.
                    ContributionGraph3D(grid: buildGrid(year: gridYear, perDayMap: stats.perDayMap))
                        .frame(height: 196)
                } else if isHeatmap {
                    // Shorter than the 3D slot (196) — the flat grid's own
                    // content is ~109pt tall; round 2 narrows its top/bottom
                    // whitespace instead of matching 3D's height (design call,
                    // costs a card-height jump when toggling from Bars/3D).
                    ContributionHeatmap(
                        grid: buildGrid(year: gridYear, perDayMap: stats.perDayMap), metric: metric,
                        year: gridYear)
                        .frame(height: 130)
                        .panelCrossfade(metricRaw)
                } else {
                    UsageBarsChart(
                        bars: bars, metric: metric, metricRaw: metricRaw,
                        stackByRaw: stackByRaw, showsTooltip: showsTooltip)
                    HStack {
                        axisLabel(bars.first?.date)
                        Spacer()
                        axisLabel(bars.last?.date)
                    }
                    legendView(legend)
                }
            }
            .panelSwitchAnimation("\(chartViewRaw)|\(stackByRaw)|\(metricRaw)")
        }
    }

    // MARK: - Header toggles

    private var chartMenu: some View {
        Menu {
            Picker("Chart", selection: $chartViewRaw) {
                ForEach(ChartView.allCases, id: \.self) { view in
                    Text(view.label.localized).tag(view.rawValue)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            if chartView == .trend {
                Image(systemName: "chart.xyaxis.line")
                    .frame(width: 24, height: 20)
            } else {
                Text(chartView.label.localized)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(chartView == .trend ? .hidden : .visible)
        .fixedSize()
        .help("Chart".localized + " (⌘G)")
        .accessibilityLabel("Chart")
        .accessibilityValue(chartView.label.localized)
    }

    private var metricPicker: some View {
        picker(selection: $metricRaw, options: [
            (ChartMetric.tokens.rawValue, "Tokens"), (ChartMetric.cost.rawValue, "Price"),
        ])
    }

    @ViewBuilder private var togglesRow: some View {
        // Model/Agent stacking only makes sense for stacked bars — a single
        // color-ramped heatmap cell or a 3D box has nowhere to stack
        // (FLAT-HEATMAP invariant 8). The Tokens/Price metric still applies
        // to both Bars and Heatmap; 3D has neither toggle.
        if !is3D {
            HStack(spacing: 4) {
                Spacer()
                if !isHeatmap {
                    picker(selection: $stackByRaw, options: [
                        (StackBy.model.rawValue, "Model"), (StackBy.agent.rawValue, "Agent"),
                    ])
                }
                metricPicker
            }
        }
    }

    /// Now a shared component — a second card needed the same control.
    private func picker(selection: Binding<String>, options: [(String, String)]) -> some View {
        SegmentedPicker(
            selection: selection,
            options: options.map { (value: $0.0, label: $0.1) })
    }

    // MARK: - Legend

    @ViewBuilder private func legendView(_ legend: [DaySegment]) -> some View {
        let shown = Array(legend.prefix(Self.legendMax))
        let hidden = legend.count - shown.count
        if !shown.isEmpty {
            FlowLayout(hSpacing: 8, vSpacing: 3) {
                ForEach(shown, id: \.key) { item in
                    HStack(spacing: 4) {
                        Circle().fill(Color(hex: item.color)).frame(width: 6, height: 6)
                        Text(item.label).lineLimit(1)
                    }
                    .font(NativeDesign.detailFont)
                    .foregroundStyle(.secondary)
                    .help(item.label)
                }
                if hidden > 0 {
                    Text("+\(hidden)")
                        .font(NativeDesign.detailFont)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    private func axisLabel(_ date: String?) -> some View {
        Text(date.map(Format.monthDay) ?? "")
            .font(NativeDesign.detailFont)
            .foregroundStyle(.tertiary)
    }
}
private struct UsageChartTooltipLayer<Content: View>: View {
    @State private var showsTooltip = false
    let content: (Binding<Bool>) -> Content

    var body: some View {
        content($showsTooltip)
            .zIndex(showsTooltip ? 1 : 0)
    }
}


/// Hover belongs to the rendered window, not the history/legend builder.
private struct UsageBarsChart: View {
    let bars: [DayBar]
    let metric: ChartMetric
    let metricRaw: String
    let stackByRaw: String
    @Binding var showsTooltip: Bool
    @State private var hoverIndex: Int?
    @State private var hoverPoint: CGPoint = .zero
    @State private var tooltipSize: CGSize = .zero
    @Environment(\.popoverScrollViewport) private var popoverScrollViewport

    private var tooltipIndex: Int? {
        guard let hoverIndex, bars.indices.contains(hoverIndex),
              !bars[hoverIndex].isEmpty else { return nil }
        return hoverIndex
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let barWidth = (width - UsageChartGeometry.gap * CGFloat(max(bars.count - 1, 0)))
                / CGFloat(max(bars.count, 1))
            let maxValue = max(bars.map(barTotal).max() ?? 1, metric == .cost ? 0.000001 : 1)
            // Anchor X on the bar center (pre-change feel); Y tracks the
            // cursor so region-dodge can flip above/below inside the chart.
            let anchor: CGPoint = {
                guard let index = hoverIndex, bars.indices.contains(index) else {
                    return hoverPoint
                }
                let frame = UsageChartGeometry.barFrame(index: index, barWidth: barWidth)
                return CGPoint(x: frame.midX, y: hoverPoint.y)
            }()

            ZStack(alignment: .topLeading) {
                canvas(bars: bars, barWidth: barWidth, maxValue: maxValue)
                    .panelChartRegrow("\(metricRaw)|\(stackByRaw)")
                if let index = tooltipIndex {
                    let bar = bars[index]
                    let total = barTotal(bar)
                    if total > 0 {
                        let frame = UsageChartGeometry.barFrame(index: index, barWidth: barWidth)
                        let height = CGFloat(total / maxValue) * (geo.size.height - 8)
                        RoundedRectangle(cornerRadius: min(2, height / 2))
                            .stroke(Color.primary.opacity(0.85), lineWidth: 1)
                            .frame(width: barWidth, height: height)
                            .position(x: frame.midX, y: geo.size.height - 1 - height / 2)
                            .shadow(color: Color.primary.opacity(0.65), radius: 3)
                            .allowsHitTesting(false)
                    }
                    let measuredSize = tooltipSize == .zero
                        ? CGSize(width: Self.tooltipWidth, height: 120)
                        : tooltipSize
                    let offset = PopoverTooltipPlacement.offset(
                        anchor: anchor,
                        tooltipSize: measuredSize,
                        containerFrame: geo.frame(in: .global),
                        viewport: popoverScrollViewport)
                    tooltip(bar)
                        .offset(offset ?? .zero)
                }
            }
            // One continuous hover on the chart (not per-bar) — smoother and
            // matches the pre-change dodge path. Gap pixels attach to the
            // left bar via floor division (see `UsageChartGeometry.barIndex`).
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case let .active(point):
                    hoverIndex = UsageChartGeometry.barIndex(
                        atX: point.x, barWidth: barWidth, count: bars.count)
                    hoverPoint = point
                case .ended:
                    hoverIndex = nil
                }
            }
        }
        .frame(height: UsageChartGeometry.chartHeight)
        .onChange(of: tooltipIndex != nil, initial: true) {
            showsTooltip = tooltipIndex != nil
        }
        .onDisappear {
            hoverIndex = nil
            showsTooltip = false
        }
    }

    private func canvas(bars: [DayBar], barWidth: CGFloat, maxValue: Double) -> some View {
        Canvas { context, size in
            let bottom = size.height - 1
            // Axis line.
            context.fill(
                Path(CGRect(x: 0, y: bottom, width: size.width, height: 1)),
                with: .color(.secondary.opacity(0.3)))

            for (index, bar) in bars.enumerated() {
                let frame = UsageChartGeometry.barFrame(index: index, barWidth: barWidth)
                let total = barTotal(bar)
                if total <= 0 {
                    context.fill(
                        Path(roundedRect: CGRect(x: frame.minX, y: bottom - 2, width: barWidth, height: 2),
                             cornerRadius: 1),
                        with: .color(.secondary.opacity(0.15)))
                    continue
                }
                let totalHeight = CGFloat(total / maxValue) * (size.height - 8)
                var y = bottom
                for segment in bar.segments {
                    let h = totalHeight * CGFloat(segValue(segment) / total)
                    guard h > 0 else { continue }
                    y -= h
                    context.fill(
                        Path(roundedRect: CGRect(x: frame.minX, y: y, width: barWidth, height: h),
                             cornerRadius: min(2, h / 2)),
                        with: .color(Color(hex: segment.color).opacity(0.86)))
                }
            }
        }
    }


    private func barTotal(_ bar: DayBar) -> Double {
        metric == .cost ? bar.totalCost : Double(bar.totalTokens)
    }

    private func segValue(_ segment: DaySegment) -> Double {
        metric == .cost ? segment.cost : Double(segment.tokens)
    }

    // MARK: - Tooltip

    private static let tooltipWidth: CGFloat = 210

    private func tooltip(_ bar: DayBar) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Format.monthDay(bar.date))
                .font(NativeDesign.bodyFont.weight(.semibold))
            HStack {
                Text("%@ tokens".localized(Format.exactTokens(bar.totalTokens)))
                Spacer()
                Text(Format.money(tokens: bar.totalTokens, cost: bar.totalCost))
            }
            .font(NativeDesign.detailFont)
            .foregroundStyle(.secondary)
            ForEach(
                bar.segments.sorted { $0.tokens > $1.tokens }.prefix(6), id: \.key
            ) { segment in
                HStack(spacing: 4) {
                    Circle().fill(Color(hex: segment.color)).frame(width: 5, height: 5)
                    Text(segment.label).lineLimit(1)
                    Spacer()
                    Text("\(Format.compactTokens(segment.tokens)) · \(Format.money(tokens: segment.tokens, cost: segment.cost))")
                        .foregroundStyle(.secondary)
                }
                .font(NativeDesign.detailFont)
                .help(segment.label)
            }
        }
        .padding(8)
        .frame(width: Self.tooltipWidth, alignment: .leading)
        .tooltipSurface()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { tooltipSize = $0 }
        .allowsHitTesting(false)
    }
}
