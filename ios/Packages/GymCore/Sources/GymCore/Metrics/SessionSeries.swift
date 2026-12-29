import Foundation

/// One workout's entry for an exercise, with the workout's id and date.
public struct ExerciseSession: Sendable, Equatable {
    public let workoutId: UUID
    public let date: Date
    public let entry: WorkoutEntry

    public init(workoutId: UUID, date: Date, entry: WorkoutEntry) {
        self.workoutId = workoutId
        self.date = date
        self.entry = entry
    }
}

public enum SessionMetric: String, CaseIterable, Sendable {
    case e1RM, weight, volume, reps
}

/// A session's value for a metric: kg, or a rep count for `.reps`.
public struct SessionPoint: Sendable, Equatable {
    public let workoutId: UUID
    public let date: Date
    public let value: Double

    public init(workoutId: UUID, date: Date, value: Double) {
        self.workoutId = workoutId
        self.date = date
        self.value = value
    }
}

public struct SeriesSummary: Sendable, Equatable {
    public let last: Double
    public let best: Double
    public let changePercent: Int
    public let since: Date

    public init(last: Double, best: Double, changePercent: Int, since: Date) {
        self.last = last
        self.best = best
        self.changePercent = changePercent
        self.since = since
    }
}

public enum SessionSeries {
    /// One point per session, oldest first. A session with no value for the metric (no working sets, or only
    /// zero-kg sets for a weight metric) is skipped, so a chart never shows a fake zero.
    public static func points(_ sessions: [ExerciseSession], metric: SessionMetric) -> [SessionPoint] {
        sessions
            .sorted { $0.date < $1.date }
            .compactMap { session in
                value(session.entry, metric: metric).map {
                    SessionPoint(workoutId: session.workoutId, date: session.date, value: $0)
                }
            }
    }

    /// Last and best values, and the change from the first point to the last. Nil when there are no points.
    public static func summary(_ points: [SessionPoint]) -> SeriesSummary? {
        guard let first = points.first, let last = points.last else { return nil }
        let change = first.value > 0 ? ((last.value - first.value) / first.value * 100).rounded() : 0
        return SeriesSummary(last: last.value, best: points.map(\.value).max() ?? last.value,
                             changePercent: Int(change), since: first.date)
    }

    private static func value(_ entry: WorkoutEntry, metric: SessionMetric) -> Double? {
        let result: Double?
        switch metric {
        case .e1RM: result = WorkoutMetrics.bestE1RM(entry)
        case .weight: result = WorkoutMetrics.workingSets(entry).map(\.weightKg).max()
        case .volume: result = WorkoutMetrics.volumeKg(entry)
        case .reps: result = Double(WorkoutMetrics.workingSets(entry).reduce(0) { $0 + $1.reps })
        }
        guard let result, result > 0 else { return nil }
        return result
    }
}
