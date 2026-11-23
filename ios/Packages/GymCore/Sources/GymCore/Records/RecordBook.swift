import Foundation

/// The kinds of personal record, declared in importance order (`Comparable` follows it).
public enum RecordType: Hashable, Sendable, Comparable {
    case e1RM, heaviest, bestForReps(Int), bestSet, bestSession

    private var rank: Int {
        switch self {
        case .e1RM: 0
        case .heaviest: 1
        case .bestForReps: 2
        case .bestSet: 3
        case .bestSession: 4
        }
    }

    public static func < (lhs: RecordType, rhs: RecordType) -> Bool {
        if case .bestForReps(let a) = lhs, case .bestForReps(let b) = rhs { return a < b }
        return lhs.rank < rhs.rank
    }
}

public struct RecordMark: Sendable, Equatable {
    public let type: RecordType
    /// e1RM kg, weight kg, set volume kg or session volume kg, by `type`.
    public let valueKg: Double
    /// The set that holds the record; nil for `.bestSession`.
    public let set: WorkoutSet?
    /// `.bestSession` only: working sets in that session.
    public let setCount: Int?
    public let workoutId: UUID
    /// The workout's start.
    public let date: Date
}

public struct NewRecord: Sendable, Equatable {
    public let exerciseId: String
    public let mark: RecordMark
    public let previous: RecordMark
}

public struct ExerciseRecords: Sendable, Equatable {
    public let exerciseId: String
    /// Sessions with at least one working set.
    public let sessionCount: Int
    public let marks: [RecordType: RecordMark]
    /// Oldest first; one per session that raised the e1RM record (the first included).
    public let e1RMSteps: [RecordMark]
    /// Types whose record was set in the latest session. Empty for an exercise done only once, since nothing was
    /// beaten.
    public let newInLatest: Set<RecordType>

    public func mark(_ type: RecordType) -> RecordMark? { marks[type] }
}

/// Every personal record of every exercise, replayed from the whole history so that deleting or editing a workout
/// simply changes the result. The older `RecordDetector` stays because its output is synced to older builds.
public struct RecordBook: Sendable, Equatable {
    public static let repTargets = [1, 3, 5, 8, 10, 12]
    /// A candidate must beat the record by more than this to count, so rounding noise is not a record.
    public static let toleranceKg = 0.01

    public let exercises: [String: ExerciseRecords]
    private let newByWorkout: [UUID: [NewRecord]]

    /// `recordsExercise` says whether an exercise id is rep-based. Timed and cardio exercises have no records (their
    /// sets carry a nominal one rep), so the app passes the library mode; an unknown id counts as rep-based.
    public init(workouts: [Workout], recordsExercise: (String) -> Bool = { _ in true }) {
        var marks: [String: [RecordType: RecordMark]] = [:]
        var sessionCounts: [String: Int] = [:]
        var steps: [String: [RecordMark]] = [:]
        var latestWorkout: [String: UUID] = [:]
        var newByWorkout: [UUID: [NewRecord]] = [:]

        let ordered = workouts.sorted { ($0.startedAt, $0.id.uuidString) < ($1.startedAt, $1.id.uuidString) }
        for workout in ordered {
            // Entries of one exercise in a workout merge into one session; keep first-seen order.
            var order: [String] = []
            var grouped: [String: [WorkoutEntry]] = [:]
            for entry in workout.entries {
                if grouped[entry.exerciseId] == nil { order.append(entry.exerciseId) }
                grouped[entry.exerciseId, default: []].append(entry)
            }
            for exerciseId in order {
                let entries = grouped[exerciseId] ?? []
                let sets = entries.flatMap(WorkoutMetrics.workingSets)
                guard !sets.isEmpty else { continue }
                sessionCounts[exerciseId, default: 0] += 1
                latestWorkout[exerciseId] = workout.id
                guard recordsExercise(exerciseId) else { continue }

                let candidates = Self.candidates(entries: entries, sets: sets, workout: workout)
                var improved: [(mark: RecordMark, previous: RecordMark)] = []
                var current = marks[exerciseId] ?? [:]
                for (type, candidate) in candidates {
                    guard let held = current[type] else { current[type] = candidate; continue }  // silent first mark
                    if candidate.valueKg > held.valueKg + Self.tolerance(for: candidate, sets: sets) {
                        current[type] = candidate
                        improved.append((candidate, held))
                    }
                }
                marks[exerciseId] = current
                if let e1 = candidates[.e1RM], current[.e1RM] == e1 { steps[exerciseId, default: []].append(e1) }

                let reported = Self.report(improved, exerciseId: exerciseId)
                if !reported.isEmpty { newByWorkout[workout.id, default: []].append(contentsOf: reported) }
            }
        }

        var built: [String: ExerciseRecords] = [:]
        for (exerciseId, count) in sessionCounts {
            let exerciseMarks = marks[exerciseId] ?? [:]
            let newInLatest: Set<RecordType> = count > 1
                ? Set(exerciseMarks.filter { $0.value.workoutId == latestWorkout[exerciseId] }.keys) : []
            built[exerciseId] = ExerciseRecords(exerciseId: exerciseId, sessionCount: count,
                                                marks: exerciseMarks,
                                                e1RMSteps: steps[exerciseId] ?? [],
                                                newInLatest: newInLatest)
        }
        self.exercises = built
        self.newByWorkout = newByWorkout
    }

    /// New records set by one workout, exercises in the workout's order, each sorted by importance.
    public func newRecords(in workoutId: UUID) -> [NewRecord] { newByWorkout[workoutId] ?? [] }

    // MARK: - Replay helpers

    /// Volumes add up the weight difference once per rep, so the tolerance grows with the reps behind the value:
    /// a weight that differs by less than 0.01 kg is never a record, whatever the reps.
    private static func tolerance(for mark: RecordMark, sets: [WorkoutSet]) -> Double {
        switch mark.type {
        case .bestSet:
            return toleranceKg * Double(mark.set?.reps ?? 1) * (mark.set?.multiplier ?? 1)
        case .bestSession:
            return toleranceKg * sets.reduce(0) { $0 + Double($1.reps) * $1.multiplier }
        default:
            return toleranceKg
        }
    }

    /// The best candidate of each type in one session. The first set wins a tie inside the session.
    private static func candidates(entries: [WorkoutEntry], sets: [WorkoutSet], workout: Workout) -> [RecordType: RecordMark] {
        var result: [RecordType: RecordMark] = [:]
        func offer(_ type: RecordType, _ value: Double, _ set: WorkoutSet) {
            if let held = result[type], value <= held.valueKg { return }
            result[type] = RecordMark(type: type, valueKg: value, set: set, setCount: nil,
                                      workoutId: workout.id, date: workout.startedAt)
        }
        for set in sets where set.weightKg > 0 && set.reps >= 1 {
            if let e1 = OneRepMax.estimate(weightKg: set.weightKg, reps: set.reps) { offer(.e1RM, e1, set) }
            offer(.heaviest, set.weightKg, set)
            for n in repTargets where set.reps >= n { offer(.bestForReps(n), set.weightKg, set) }
            offer(.bestSet, set.weightKg * Double(set.reps) * set.multiplier, set)
        }
        let volume = entries.reduce(0) { $0 + WorkoutMetrics.volumeKg($1) }
        if volume > 0 {
            result[.bestSession] = RecordMark(type: .bestSession, valueKg: volume, set: nil, setCount: sets.count,
                                              workoutId: workout.id, date: workout.startedAt)
        }
        return result
    }

    /// Trims the raw improvements to what is worth showing: no best-for-1 (it equals heaviest), only the largest
    /// new rep target of each set, and no rep target from the set that set the new heaviest.
    private static func report(_ improved: [(mark: RecordMark, previous: RecordMark)], exerciseId: String) -> [NewRecord] {
        let items = improved.filter { $0.mark.type != .bestForReps(1) }
        let heaviestSet = items.first { $0.mark.type == .heaviest }?.mark.set
        func repTarget(_ type: RecordType) -> Int? {
            if case .bestForReps(let n) = type { return n }
            return nil
        }
        var largestBySet: [UUID: Int] = [:]
        for item in items {
            guard let n = repTarget(item.mark.type), let id = item.mark.set?.id else { continue }
            largestBySet[id] = max(largestBySet[id] ?? 0, n)
        }
        let kept = items.filter { item in
            guard let n = repTarget(item.mark.type) else { return true }
            guard let id = item.mark.set?.id else { return false }
            return n == largestBySet[id] && id != heaviestSet?.id
        }
        return kept.sorted { $0.mark.type < $1.mark.type }
            .map { NewRecord(exerciseId: exerciseId, mark: $0.mark, previous: $0.previous) }
    }
}
