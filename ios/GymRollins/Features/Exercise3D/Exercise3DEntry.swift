import Foundation

/// One exercise with a 3D version: the same JSON shape as an upstream catalogue entry, so the player can read it.
struct Exercise3DEntry: Codable, Equatable, Sendable {
    struct Muscle: Codable, Equatable, Sendable {
        let name: String
        /// The hardest working muscle has 1.
        let share: Float
    }

    struct Mistake: Codable, Equatable, Sendable, Identifiable {
        let id, region, label: String

        /// For VoiceOver. On screen the colour says that it is a mistake.
        var spokenLabel: String { "Mistake: \(label)" }
    }

    let id, name: String
    let frames, fps: Int
    let muscles: [Muscle]
    let mistakes: [Mistake]
}
