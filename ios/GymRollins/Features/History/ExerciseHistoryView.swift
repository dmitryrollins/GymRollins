import Charts
import GymCore
import SwiftUI

/// History (list) / Trends (metric switch and Swift Charts line) / Records for one exercise, opened from Logging's
/// History chip (as a sheet, wrapped in its own `NavigationStack` at the presentation site) or
/// pushed from Body's strength row (inside Body's existing `NavigationStack`). Never wraps its
/// own `NavigationStack`: nesting one inside the caller's stack breaks the push from Body.
struct ExerciseHistoryView: View {
    let exerciseId: String
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var section = Section.history
    @State private var history: [SessionResult] = []
    @State private var sessions: [ExerciseSession] = []
    @State private var strength: StrengthReport?

    /// Reload when the exercise changes or a stored workout is edited or deleted (e.g. from a Records row).
    private struct ReloadKey: Equatable { let exerciseId: String; let revision: Int }

    private enum Section: CaseIterable {
        case history, trends, records
        var title: String {
            switch self {
            case .history: "History"
            case .trends: "Trends"
            case .records: "Records"
            }
        }
    }

    private var unit: WeightUnit { env.profile.unit }
    private var exerciseName: String { DisplayName.of(env.library.exercise(exerciseId)?.name ?? exerciseId) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                DisplayTitle(text: exerciseName, size: 30)
                if let lift = StrengthLift.lift(forExercise: exerciseId) { strengthCard(lift) }
                Picker("Section", selection: $section) {
                    ForEach(Section.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("history.section")
                switch section {
                case .history: historyList
                case .trends: trends
                case .records: ExerciseRecordsContent(exerciseId: exerciseId)
                }
            }
            .padding(20)
        }
        .background(Theme.background)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: ReloadKey(exerciseId: exerciseId, revision: env.dataRevision)) {
            history = (try? env.workouts.history(exerciseId: exerciseId, limit: 20)) ?? []
            sessions = (try? env.workouts.exerciseSessions(exerciseId: exerciseId, limit: 10)) ?? []
        }
        .insightsRefresh {
            strength = StrengthLift.lift(forExercise: exerciseId) == nil ? nil : env.strengthReport()
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }.accessibilityIdentifier("history.close")
            }
        }
    }

    // MARK: Strength level

    @ViewBuilder
    private func strengthCard(_ lift: StrengthLift) -> some View {
        if let report = strength, let row = report.row(lift) {
            SolidCard {
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(text: "Strength level")
                    StrengthLevelRow(row: row, unit: unit)
                    if let missing = StrengthText.missing(report.missing) {
                        Text(missing + " (Body tab \u{203A} Strength level)")
                            .font(.caption).foregroundStyle(Theme.textTertiary)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("history.strength")
        }
    }

    // MARK: History

    @ViewBuilder
    private var historyList: some View {
        if history.isEmpty {
            emptyState
        } else {
            VStack(spacing: 0) {
                ForEach(Array(history.enumerated()), id: \.offset) { _, session in
                    HStack {
                        Text(session.date.formatted(.dateTime.day().month(.abbreviated)))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Text(sessionSummary(session)).font(.footnote).foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.vertical, 10)
                    .overlay(alignment: .bottom) { Divider().background(Theme.divider) }
                }
            }
        }
    }

    private func sessionSummary(_ session: SessionResult) -> String {
        "\(session.reps.count) \u{00D7} \(session.reps.first ?? 0) @ "
            + WeightFormatter.format(kg: session.weightKg, lb: session.weightLb, unit: unit)
    }

    // MARK: Trends

    @ViewBuilder
    private var trends: some View {
        if sessions.isEmpty {
            emptyState
        } else {
            ExerciseTrendsCard(title: nil, subtitle: "Each session, last 10", sessions: sessions, unit: unit)
        }
    }

    private var emptyState: some View {
        Text("No history yet.").foregroundStyle(Theme.textSecondary)
    }
}
