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

extension UsageTrend.Amount {
    /// Preserve three significant digits for single-digit billions on the chart.
    func chartLabel(_ metric: ChartMetric) -> String {
        if metric == .tokens, (1_000_000_000..<10_000_000_000).contains(tokens) {
            return (Double(tokens) / 1_000_000_000).formatted(.number.precision(.fractionLength(0...2))) + "B"
        }
        if metric == .cost, cost >= 1_000 {
            return "$" + cost.formatted(.number.precision(.fractionLength(2)))
        }
        return display(metric)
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
    @AppStorage("tokenbar.chart.barDays") private var barDays = DayBars.window
    @State private var showsTotals = false

    private var chartView: ChartView { ChartView(raw: chartViewRaw) }
    private var stackBy: StackBy { StackBy(rawValue: stackByRaw) ?? .model }
    private var metric: ChartMetric { ChartMetric(rawValue: metricRaw) ?? .tokens }

    var body: some View {
        switch chartView {
        case .bars, .trend:
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    period.font(NativeDesign.sectionFont)
                    Spacer(minLength: 4)
                    metricPicker
                    chartMenu
                }
                if chartView == .bars {
                    let days = DayBars.build(
                        payload: payload, clientIds: clientIds, stackBy: stackBy,
                        colors: colors, rangeEnd: stats.dateRange.end, year: year, today: Format.todayKey())
                    let window = BarsWindow(days: days, length: barDays, metric: metric)
                    headline(window.total)
                    UsageBarsChart(window: window, stackBy: $stackByRaw)
                        .panelCrossfade("\(metricRaw)|\(stackByRaw)|\(barDays)")
                } else {
                    headline(UsageTrend.Amount(tokens: stats.totalTokens, cost: stats.totalCost),
                             activeDays: stats.activeDays)
                    UsageTrendChart(trend: UsageTrend(
                        payload: payload, clientIds: clientIds, range: stats.dateRange, metric: metric))
                        .panelCrossfade(metricRaw)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
        case .heatmap, .threeD:
            calendar
        }
    }

    @ViewBuilder private var period: some View {
        if chartView == .bars {
            Menu {
                Picker("Range", selection: $barDays) {
                    ForEach(BarsWindow.lengths, id: \.self) { length in
                        Text("Last %lld days".localized(length)).tag(length)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Text("Last %lld days".localized(BarsWindow.validLength(barDays)))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        } else {
            Text(year ?? "All time".localized)
        }
    }

    private func headline(_ amount: UsageTrend.Amount, activeDays: Int? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Button {
                showsTotals.toggle()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(amount.chartLabel(metric))
                        .font(.system(size: 34, weight: .semibold).monospacedDigit())
                        .minimumScaleFactor(0.65)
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
                VStack(alignment: .leading, spacing: NativeDesign.spacing) {
                    Text(year ?? "All time".localized).font(NativeDesign.sectionFont)
                    TokenUsageRow(stats: stats)
                }
                .frame(width: 340)
                .padding()
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            Group {
                if let activeDays {
                    Text("%lld active days".localized(activeDays))
                } else if metric == .tokens {
                    Text(amount.chartLabel(.cost))
                } else {
                    Text("%@ tokens".localized(amount.chartLabel(.tokens)))
                }
            }
            .font(NativeDesign.bodyFont.monospacedDigit())
            .foregroundStyle(.secondary)
            .minimumScaleFactor(0.8)
        }
        .lineLimit(1)
    }

    private var calendar: some View {
        let gridYear = year ?? String(Format.todayKey().prefix(4))
        let grid = buildGrid(year: gridYear, perDayMap: stats.perDayMap)
        return DashCard("Token Usage", subtitle: "Full year", trailing: { chartMenu }) {
            if chartView == .threeD {
                ContributionGraph3D(grid: grid)
                    .frame(height: 196)
            } else {
                HStack {
                    Spacer()
                    metricPicker
                }
                ContributionHeatmap(grid: grid, metric: metric, year: gridYear)
                    .frame(height: 130)
                    .panelCrossfade(metricRaw)
            }
        }
        .panelSwitchAnimation("\(chartViewRaw)|\(metricRaw)")
    }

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
            if chartView == .bars {
                Image(systemName: "chart.bar.fill")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 22, height: 22)
            } else if chartView == .trend {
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
        SegmentedPicker(selection: $metricRaw, options: [
            (value: ChartMetric.tokens.rawValue, label: "Tokens"),
            (value: ChartMetric.cost.rawValue, label: "Price"),
        ])
    }
}
