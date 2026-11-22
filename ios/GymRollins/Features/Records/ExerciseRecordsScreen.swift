import SwiftUI

/// Records for one exercise on their own, for a sheet: the caller wraps it in a `NavigationStack`.
struct ExerciseRecordsScreen: View {
    let exerciseId: String
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    private var exerciseName: String { DisplayName.of(env.library.exercise(exerciseId)?.name ?? exerciseId) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    Text(exerciseName).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary)
                    Text("Records").font(.subheadline).foregroundStyle(Theme.record)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Theme.cardInner, in: .capsule)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                ExerciseRecordsContent(exerciseId: exerciseId)
            }
            .padding(20)
        }
        .background(Theme.background)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }.accessibilityIdentifier("records.close")
            }
        }
    }
}
