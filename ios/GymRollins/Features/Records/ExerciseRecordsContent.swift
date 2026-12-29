import Charts
import GymCore
import SwiftUI

/// One exercise's records: the top three, best weight by reps, best set and session, and the 1RM record over time.
/// It has no navigation stack of its own; rows open their workout with a destination-closure link, which works in
/// Body's stack and in a sheet's alike.
struct ExerciseRecordsContent: View {
    let exerciseId: String
    @Environment(AppEnvironment.self) private var env

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var unit: WeightUnit { env.profile.unit }

    var body: some View {
        let records = env.recordBook().exercises[exerciseId]
        if let records, !records.marks.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                topCard(records)
                repsCard(records)
                bestCard(records)
                if records.e1RMSteps.count >= 2 { chartCard(records.e1RMSteps) }
            }
        } else {
            Text(RecordsText.noRecords(sessionCount: records?.sessionCount ?? 0))
                .foregroundStyle(Theme.textSecondary)
                .accessibilityIdentifier("records.empty")
        }
    }

    // MARK: Top

    private func topCard(_ records: ExerciseRecords) -> some View {
        SolidCard {
            // Side by side while the three numbers fit whole; stacked when they don't (big numbers, large text
            // sizes) rather than shrunk until the audit flags them clipped.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) { topStats(records) }
                VStack(alignment: .leading, spacing: 12) { topStats(records) }
            }
        }
    }

    @ViewBuilder
    private func topStats(_ records: ExerciseRecords) -> some View {
        stat("Estimated 1RM", records.mark(.e1RM).map { RecordsText.converted(kg: $0.valueKg, unit: unit) },
             Theme.record, "e1RM")
        stat("Heaviest", records.mark(.heaviest).map { RecordsText.weight($0, unit: unit) },
             Theme.textPrimary, "heaviest")
        stat("Best session", records.mark(.bestSession).map { WeightFormatter.volume(kg: $0.valueKg, unit: unit) },
             Theme.textPrimary, "session")
    }

    private func stat(_ label: String, _ value: String?, _ color: Color, _ id: String) -> some View {
        let text = value ?? "\u{2014}"
        return VStack(alignment: .leading, spacing: 2) {
            Text(text).font(Theme.number(20)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
            Text(label).font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(text)")
        .accessibilityIdentifier("records.top.\(id)")
    }

    // MARK: Best weight by reps

    @ViewBuilder
    private func repsCard(_ records: ExerciseRecords) -> some View {
        let rows = RecordBook.repTargets.compactMap { n in records.mark(.bestForReps(n)).map { (n, $0) } }
        if !rows.isEmpty {
            SolidCard {
                VStack(alignment: .leading, spacing: 0) {
                    SectionLabel(text: "Best weight by reps").padding(.bottom, 6)
                    ForEach(rows, id: \.0) { n, mark in
                        link(mark.workoutId, id: "records.reps.\(n)") {
                            repsRow(n, mark, new: records.newInLatest.contains(.bestForReps(n)))
                        }
                    }
                }
            }
        }
    }

    /// One line while it fits; at accessibility sizes the weight and date go under the label so no value breaks.
    @ViewBuilder
    private func repsRow(_ n: Int, _ mark: RecordMark, new: Bool) -> some View {
        let label = HStack(spacing: 8) {
            Text(RecordsText.repsLabel(n)).foregroundStyle(Theme.textPrimary)
            if new { Badge(text: "New", kind: .record) }
        }
        let weight = Text(RecordsText.unbroken(RecordsText.weight(mark, unit: unit))).font(Theme.number(17))
            .foregroundStyle(Theme.textPrimary).fixedSize(horizontal: false, vertical: true)
        let date = Text(RecordsText.date(mark.date)).font(.footnote).foregroundStyle(Theme.textSecondary)
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                label
                weight
                date
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 8) {
                label
                Spacer()
                weight
                date
            }
        }
    }

    // MARK: Best set and session

    @ViewBuilder
    private func bestCard(_ records: ExerciseRecords) -> some View {
        if let set = records.mark(.bestSet), let session = records.mark(.bestSession) {
            SolidCard {
                VStack(alignment: .leading, spacing: 0) {
                    link(set.workoutId, id: "records.bestSet") {
                        bestRow("Best set", RecordsText.bestSet(set, unit: unit), new: records.newInLatest.contains(.bestSet))
                    }
                    link(session.workoutId, id: "records.bestSession") {
                        bestRow("Best session", RecordsText.bestSession(session),
                                new: records.newInLatest.contains(.bestSession))
                    }
                }
            }
        }
    }

    private func bestRow(_ title: String, _ detail: String, new: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                if new { Badge(text: "New", kind: .record) }
            }
            Text(detail).foregroundStyle(Theme.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A row that opens the workout; the chevron is drawn here so every row has one.
    private func link<Label: View>(_ workoutId: UUID, id: String, @ViewBuilder label: () -> Label) -> some View {
        let content = label()
        return NavigationLink {
            WorkoutDetailView(workoutId: workoutId)
        } label: {
            HStack {
                content
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    // MARK: Chart

    private func chartCard(_ steps: [RecordMark]) -> some View {
        let shown = steps.map { (date: $0.date, value: UnitConverter.fromKg($0.valueKg, to: unit)) }
        return SolidCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Estimated 1RM record over time")
                Chart {
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, step in
                        LineMark(x: .value("Date", step.date), y: .value(unit.rawValue, step.value))
                            .interpolationMethod(.stepEnd)
                            .foregroundStyle(Theme.record)
                    }
                    if let last = shown.last {
                        PointMark(x: .value("Date", last.date), y: .value(unit.rawValue, last.value))
                            .foregroundStyle(Theme.record).symbolSize(110)
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartYAxisLabel(unit.rawValue, position: .top, alignment: .leading)
                .frame(height: 150)
                .accessibilityIdentifier("records.chart")
                .accessibilityChartDescriptor(RecordsChartDescriptor(unitName: unit.rawValue, points: shown))
            }
        }
    }
}

/// VoiceOver's reading of the step chart: how many records and the first and last 1RM.
private struct RecordsChartDescriptor: AXChartDescriptorRepresentable {
    let unitName: String
    let points: [(date: Date, value: Double)]

    func makeChartDescriptor() -> AXChartDescriptor {
        let values = points.map(\.value)
        let x = AXCategoricalDataAxisDescriptor(title: "Record", categoryOrder: points.map { RecordsText.date($0.date) })
        let y = AXNumericDataAxisDescriptor(title: unitName, range: (values.min() ?? 0)...(values.max() ?? 0),
                                            gridlinePositions: []) { WeightFormatter.number($0) }
        let series = AXDataSeriesDescriptor(name: "Estimated 1RM", isContinuous: false, dataPoints: points.map {
            AXDataPoint(x: RecordsText.date($0.date), y: $0.value)
        })
        let first = WeightFormatter.number(values.first ?? 0), last = WeightFormatter.number(values.last ?? 0)
        return AXChartDescriptor(title: "Estimated 1RM record, from \(first) to \(last) \(unitName)",
                                 summary: "\(points.count) records", xAxis: x, yAxis: y, additionalAxes: [],
                                 series: [series])
    }
}
