import GymCore
import SwiftUI

/// Post-workout recap: a duration/sets/volume/records stat grid, any new personal records, what the workout added to
/// its gym's equipment, and a line per exercise. "Done" ends the session and closes the workout cover.
struct SummaryView: View {
    let summary: WorkoutSummary
    let workout: Workout
    var learned: LearnedEquipment? = nil
    let done: () -> Void
    @Environment(AppEnvironment.self) private var env
    @State private var recordsExercise: String?

    /// Records this workout set, from the whole history. `summary.records` is only the saved (older-format) copy.
    private var newRecords: [NewRecord] { env.recordBook().newRecords(in: workout.id) }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let records = newRecords
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                statGrid(recordCount: records.count)
                CalorieCard(estimate: env.calories.estimate(workout), healthStatus: env.health.exportStatus(for: workout),
                            prefix: "summary")
                if !records.isEmpty { recordsCard(records) }
                if let learned { learnedCard(learned) }
                SummaryInsightsSection(workout: workout)
                exerciseList
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.top, 58)
            .padding(.bottom, 110)
        }
        .background(Theme.background)
        .sheet(isPresented: Binding(get: { recordsExercise != nil }, set: { if !$0 { recordsExercise = nil } })) {
            if let id = recordsExercise { NavigationStack { ExerciseRecordsScreen(exerciseId: id) } }
        }
        .safeAreaInset(edge: .bottom) {
            PrimaryGlassButton(title: "Done", identifier: "summary.done", action: done)
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 8)
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("WORKOUT COMPLETE")
                .font(.footnote.weight(.bold))
                .kerning(0.8)
                .foregroundStyle(Theme.success)
            Text(workout.name)
                .font(Theme.display(44))
                .foregroundStyle(Theme.textPrimary)
                .accessibilityIdentifier("summary.title")
            Text(subtitle).font(.subheadline).foregroundStyle(Theme.textSecondary)
        }
    }

    private var subtitle: String {
        let date = workout.startedAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        let count = workout.entries.count
        return "\(date) \u{00B7} \(count) exercise\(count == 1 ? "" : "s")"
    }

    // MARK: Stat grid

    /// Two tiles a row; one at accessibility sizes, where a value such as "4,650 lb" would not fit half the width.
    private func statGrid(recordCount: Int) -> some View {
        let columns = dynamicTypeSize.isAccessibilitySize ? [GridItem(.flexible())]
                                                           : [GridItem(.flexible()), GridItem(.flexible())]
        return LazyVGrid(columns: columns, spacing: 8) {
            stat(label: "Duration", value: DurationFormatter.clock(summary.durationSeconds), identifier: "summary.duration")
            stat(label: "Sets", value: "\(summary.workingSets)", identifier: "summary.sets")
            stat(label: "Volume", value: volumeText, identifier: "summary.volume")
            stat(label: "Records", value: "\(recordCount)", identifier: "summary.records", tint: Theme.record)
        }
    }

    private func stat(label: String, value: String, identifier: String, tint: Color = Theme.textPrimary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(Theme.textSecondary)
            Text(RecordsText.unbroken(value)).font(Theme.number(28)).foregroundStyle(tint)
                .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier(identifier)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.card, in: .rect(cornerRadius: 14))
    }

    private var volumeText: String {
        WeightFormatter.volume(kg: summary.volumeKg, unit: env.profile.unit)
    }

    // MARK: Records

    private func recordsCard(_ records: [NewRecord]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("NEW RECORDS")
                .font(.footnote.weight(.bold))
                .kerning(0.7)
                .foregroundStyle(Theme.record)
            ForEach(Array(records.enumerated()), id: \.offset) { index, record in
                recordRow(record, index: index)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.record.opacity(0.14), in: .rect(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.record.opacity(0.28), lineWidth: 1)
        }
    }

    private func recordRow(_ record: NewRecord, index: Int) -> some View {
        let line = RecordsText.summaryLine(record, unit: env.profile.unit)
        return Button { recordsExercise = record.exerciseId } label: {
            let title = VStack(alignment: .leading, spacing: 2) {
                Text(exerciseName(record.exerciseId))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(line.detail).font(.caption).foregroundStyle(Theme.textSecondary)
            }
            let value = Text(RecordsText.unbroken(line.value)).font(Theme.number(17)).foregroundStyle(Theme.record)
                .fixedSize(horizontal: false, vertical: true)
            let chevron = Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.textTertiary).accessibilityHidden(true)
            // Beside each other while they fit; at accessibility sizes the value goes under the text, so neither is
            // squeezed into a sliver where words break.
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "trophy.fill").foregroundStyle(Theme.record)
                        VStack(alignment: .leading, spacing: 6) {
                            title
                            value
                        }
                        Spacer(minLength: 8)
                        chevron
                    }
                } else {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "trophy.fill").foregroundStyle(Theme.record)
                        title
                        Spacer(minLength: 8)
                        value
                        chevron
                    }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("summary.record.\(index)")
    }

    private func exerciseName(_ id: String) -> String {
        DisplayName.of(env.library.exercise(id)?.name ?? id)
    }

    // MARK: Gym equipment

    /// "Added to Garage: Dumbbells (25 · 30 lb), Cable station": the gym's list grew from what was done there.
    private func learnedCard(_ learned: LearnedEquipment) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "dumbbell.fill").foregroundStyle(Theme.textSecondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Added to \(learned.gymName): \(learned.label(unit: env.profile.unit))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text("From the exercises you did there. Change it on the gym's equipment screen.")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("summary.gymEquipment")
    }

    // MARK: Per-exercise lines

    private var exerciseList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(workout.entries) { entry in
                HStack {
                    Text(exerciseName(entry.exerciseId)).font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Text(entrySummary(entry)).font(.footnote).foregroundStyle(Theme.textSecondary)
                }
                .padding(.vertical, 12)
                .overlay(alignment: .bottom) { Divider().background(Theme.divider) }
            }
        }
    }

    private func entrySummary(_ entry: WorkoutEntry) -> String {
        let working = entry.sets.filter { !$0.warmup }
        guard let first = working.first else { return "\(entry.sets.count) sets" }
        return "\(working.count) \u{00D7} \(first.reps) \u{00B7} " +
            WeightFormatter.format(kg: first.weightKg, lb: first.weightLb, unit: env.profile.unit, includeSecondary: false)
    }
}
