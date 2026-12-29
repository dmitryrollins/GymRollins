import ExercisePlayer
import SwiftUI

/// The vendored 3D player in SwiftUI. Upstream's own wrapper doesn't pass on the ready and error callbacks, which the
/// photo fallback needs. Only this file of the app imports the package: its `Exercise` has the same name as ours.
struct Exercise3DPlayer: UIViewRepresentable {
    let entry: Exercise3DEntry
    /// Holds the files in upstream's layout: clips, rigs, equipment and skins.
    let folder: URL
    let playing: Bool
    /// Nil shows the right form.
    let mistakeId: String?
    let onReady: () -> Void
    let onError: () -> Void

    /// Upstream's type has no public initialiser, so the entry goes through JSON.
    static func exercise(from entry: Exercise3DEntry) throws -> ExercisePlayer.Exercise {
        try JSONDecoder().decode(ExercisePlayer.Exercise.self, from: JSONEncoder().encode(entry))
    }

    final class Coordinator {
        var entry: Exercise3DEntry?
        var folder: URL?
        var exercise: ExercisePlayer.Exercise?
        var onReady: () -> Void = {}
        var onError: () -> Void = {}
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ExercisePlayerView {
        let view = ExercisePlayerView(frame: .zero)
        view.theme = .darkest
        // Through the coordinator, so the newest closures are the ones called.
        view.onReady = { [weak coordinator = context.coordinator] in coordinator?.onReady() }
        view.onError = { [weak coordinator = context.coordinator] _ in coordinator?.onError() }
        return view
    }

    func updateUIView(_ view: ExercisePlayerView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onReady = onReady
        coordinator.onError = onError
        let isNew = coordinator.entry != entry || coordinator.folder != folder
        if isNew {
            coordinator.entry = entry
            coordinator.folder = folder
            coordinator.exercise = try? Self.exercise(from: entry)
        }
        view.playing = playing
        view.mistake = coordinator.exercise?.mistakes.first { $0.id == mistakeId }
        guard isNew else { return }
        if let exercise = coordinator.exercise {
            view.load(exercise, .male, from: ExerciseLibrary(folder: folder), accent: UIColor(Theme.accent))
        } else {
            // Not during the view update: the caller changes its state in answer.
            Task { coordinator.onError() }
        }
    }
}
