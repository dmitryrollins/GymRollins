import Charts
import GymCore
import SwiftUI

/// One exercise's trend: a 1RM / Weight / Volume / Reps switch, three stats and a line over the last 10 sessions.
/// The metric picked is kept (`trends.metric`) and shared by every place that shows this card.
struct ExerciseTrendsCard: View {
    let title: String?
    let subtitle: String
    /// Newest first, as `exerciseSessions` returns them.
    let sessions: [ExerciseSession]
    let unit: WeightUnit
    @AppStorage("trends.metric") private var metricRaw = SessionMetric.e1RM.rawValue

    init(title: String?, subtitle: String, sessions: [ExerciseSession], unit: WeightUnit) {
        self.title = title
        self.subtitle = subtitle
        self.sessions = sessions
        self.unit = unit
    }

    private var metric: SessionMetric { SessionMetric(rawValue: metricRaw) ?? .e1RM }
    private var points: [SessionPoint] { Array(SessionSeries.points(sessions, metric: metric).suffix(10)) }

    var body: some View {
        let points = self.points
        SolidCard {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    if let title { SectionLabel(text: title) }
                    Text(subtitle).font(.footnote).foregroundStyle(Theme.textSecondary)
                }
                chips
                stats(SessionSeries.summary(points))
                if points.count >= 2 {
                    chart(points)
                } else {
                    Text(RecordsText.trendNote(sessionCount: sessions.count, pointCount: points.count, metric: metric))
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }

    // MARK: Metric switch

    /// One row while the four names fit whole; two rows of two when they don't (accessibility text sizes), so no
    /// name breaks across lines.
    private var chips: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { ForEach(SessionMetric.allCases, id: \.self, content: chip) }
            VStack(spacing: 8) {
                HStack(spacing: 8) { ForEach(Array(SessionMetric.allCases.prefix(2)), id: \.self, content: chip) }
                HStack(spacing: 8) { ForEach(Array(SessionMetric.allCases.dropFirst(2)), id: \.self, content: chip) }
            }
        }
    }

    private func chip(_ option: SessionMetric) -> some View {
        let selected = option == metric
        return Button { metricRaw = option.rawValue } label: {
            Text(Self.chipName(option))
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .foregroundStyle(selected ? Theme.onAccent : Theme.textSecondary)
                .background(selected ? Theme.primaryFill : Theme.cardInner, in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("history.metric.\(option.rawValue)")
    }

    static func yIncludesZero(_ metric: SessionMetric) -> Bool { metric == .volume || metric == .reps }

    static func chipName(_ metric: SessionMetric) -> String {
        switch metric {
        case .e1RM: "1RM"
        case .weight: "Weight"
        case .volume: "Volume"
        case .reps: "Reps"
        }
    }

    // MARK: Stats

    /// Three columns while the numbers and their labels fit whole; stacked at large text sizes, where a column would
    /// break words ("Sep-tember") and crowd the numbers.
    private func stats(_ summary: SeriesSummary?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) { statViews(summary) }
            VStack(alignment: .leading, spacing: 12) { statViews(summary) }
        }
    }

    @ViewBuilder
    private func statViews(_ summary: SeriesSummary?) -> some View {
        stat("Last session", summary.map { valueText($0.last) } ?? "\u{2014}", Theme.accent, "last")
        stat("Best", summary.map { valueText($0.best) } ?? "\u{2014}", Theme.record, "best")
        stat(summary.map { "Since \($0.since.formatted(.dateTime.month(.wide)))" } ?? "Change",
             summary.map { changeText($0.changePercent) } ?? "\u{2014}", Theme.textPrimary, "change")
    }

    private func stat(_ label: String, _ value: String, _ color: Color, _ id: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(Theme.number(22)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
            Text(label).font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(value)")
        .accessibilityIdentifier("history.stat.\(id)")
    }

    private func changeText(_ percent: Int) -> String {
        percent < 0 ? "\u{2212}\(-percent) %" : percent > 0 ? "+\(percent) %" : "0 %"
    }

    /// A point's value as text: kg converted to the profile's unit (volume with digit grouping), reps unitless.
    private func valueText(_ value: Double) -> String {
        switch metric {
        case .reps: return WeightFormatter.number(value)
        case .volume: return WeightFormatter.volume(kg: value, unit: unit)
        case .e1RM, .weight: return "\(WeightFormatter.number(UnitConverter.fromKg(value, to: unit))) \(unit.rawValue)"
        }
    }

    private func shown(_ value: Double) -> Double {
        metric == .reps ? value : UnitConverter.fromKg(value, to: unit)
    }

    // MARK: Chart

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The plot's height, growing with the text size so the axis labels keep their room.
    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 150

    private func chart(_ points: [SessionPoint]) -> some View {
        let bestValue = points.map(\.value).max()
        let yTitle = metric == .reps ? "Reps" : unit.rawValue
        return Chart {
            ForEach(points, id: \.workoutId) { point in
                LineMark(x: .value("Date", point.date), y: .value(yTitle, shown(point.value)))
                    .foregroundStyle(Theme.accent)
                PointMark(x: .value("Date", point.date), y: .value(yTitle, shown(point.value)))
                    .foregroundStyle(point.value == bestValue ? Theme.record : Theme.accent)
                    .symbolSize(point.value == bestValue ? 110 : 40)
            }
        }
        // Days, not months: the sessions of one month would otherwise all read "Sep". Fewer marks at accessibility
        // sizes, where the labels are big, and a plot that grows with the text so the labels never stack.
        .chartXAxis {
            // Charts' own pick at the default size; just the first and last session at accessibility sizes, where it
            // would still fit three labels and set them on top of each other.
            if dynamicTypeSize.isAccessibilitySize, let first = points.first?.date, let last = points.last?.date {
                // Each label hangs inward from its own end of the line, so neither is pushed off the plot.
                AxisMarks(values: [first]) { _ in
                    AxisValueLabel(anchor: .topLeading, collisionResolution: .disabled) {
                        Text(first, format: .dateTime.day().month(.abbreviated))
                    }
                }
                AxisMarks(values: [last]) { _ in
                    AxisValueLabel(anchor: .topTrailing, collisionResolution: .disabled) {
                        Text(last, format: .dateTime.day().month(.abbreviated))
                    }
                }
            } else {
                AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: dynamicTypeSize.isAccessibilitySize ? 3 : 4))
        }
        // Room inside the plot so the first and last points (the best one is drawn larger) stay off the axis labels.
        .chartXScale(range: .plotDimension(startPadding: 10, endPadding: 14))
        // Weight lines start near their lowest value so a 5 % climb is visible; volume and reps keep their zero.
        .chartYScale(domain: .automatic(includesZero: Self.yIncludesZero(metric)),
                     range: .plotDimension(startPadding: 8, endPadding: 8))
        .chartYAxisLabel(yTitle, position: .top, alignment: .leading)
        .frame(height: chartHeight)
        .accessibilityIdentifier("history.chart")
        .accessibilityChartDescriptor(TrendsDescriptor(metricName: Self.chipName(metric), unitName: yTitle,
                                                       points: points.map { ($0.date, shown($0.value)) }))
    }
}

/// VoiceOver's reading of the line: the metric, how many sessions, and the first and last values.
private struct TrendsDescriptor: AXChartDescriptorRepresentable {
    let metricName: String
    let unitName: String
    let points: [(Date, Double)]

    func makeChartDescriptor() -> AXChartDescriptor {
        let values = points.map(\.1)
        let x = AXCategoricalDataAxisDescriptor(title: "Session", categoryOrder: points.map {
            $0.0.formatted(.dateTime.day().month(.abbreviated))
        })
        let y = AXNumericDataAxisDescriptor(title: unitName, range: (values.min() ?? 0)...(values.max() ?? 0),
                                            gridlinePositions: []) { WeightFormatter.number($0) }
        let series = AXDataSeriesDescriptor(name: metricName, isContinuous: true, dataPoints: points.map {
            AXDataPoint(x: $0.0.formatted(.dateTime.day().month(.abbreviated)), y: $0.1)
        })
        let first = WeightFormatter.number(values.first ?? 0), last = WeightFormatter.number(values.last ?? 0)
        return AXChartDescriptor(title: "\(metricName) per session, from \(first) to \(last) \(unitName)",
                                 summary: "\(points.count) sessions", xAxis: x, yAxis: y, additionalAxes: [],
                                 series: [series])
    }
}
