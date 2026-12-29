import Foundation
import Testing
@testable import GymCore

@Suite struct SessionSeriesTests {
    private func session(day: Int, _ sets: [(Double, Int)]) -> ExerciseSession {
        let entry = WorkoutEntry(exerciseId: "bench", sets: sets.map { WorkoutSet(weightKg: $0.0, reps: $0.1, done: true) })
        return ExerciseSession(workoutId: UUID(), date: Date(timeIntervalSince1970: Double(day) * 86_400), entry: entry)
    }

    private func pt(_ value: Double, day: Int = 0) -> SessionPoint {
        SessionPoint(workoutId: UUID(), date: Date(timeIntervalSince1970: Double(day) * 86_400), value: value)
    }

    @Test func pointsAreOldestFirstPerMetric() {
        let s0 = session(day: 0, [(100, 5)])
        let s2 = session(day: 2, [(110, 5), (100, 8)])
        #expect(SessionSeries.points([s2, s0], metric: .volume).map(\.value) == [500, 1350])
        #expect(SessionSeries.points([s2, s0], metric: .weight).map(\.value) == [100, 110])
        #expect(SessionSeries.points([s2, s0], metric: .reps).map(\.value) == [5, 13])
        #expect(SessionSeries.points([s2, s0], metric: .e1RM).count == 2)
    }

    @Test func sessionsWithoutAValueAreSkipped() {
        let bodyweight = session(day: 1, [(0, 10)])
        let loaded = session(day: 0, [(50, 10)])
        for metric in [SessionMetric.weight, .volume, .e1RM] {
            #expect(SessionSeries.points([bodyweight, loaded], metric: metric).count == 1)
        }
        #expect(SessionSeries.points([bodyweight, loaded], metric: .reps).map(\.value) == [10, 10])
        #expect(SessionSeries.points([session(day: 0, [])], metric: .reps).isEmpty)
    }

    /// 100 kg x 1 and 80 kg x 10 in one session: the 1RM is ~106.7 kg (from 80 x 10), not the 100 kg a top-weight
    /// result would give, and an undone set never counts.
    @Test func e1RMUsesEveryDoneWorkingSet() throws {
        let entry = WorkoutEntry(exerciseId: "bench", sets: [
            WorkoutSet(weightKg: 100, reps: 1, done: true),
            WorkoutSet(weightKg: 80, reps: 10, done: true),
            WorkoutSet(weightKg: 120, reps: 5, done: false)
        ])
        let one = ExerciseSession(workoutId: UUID(), date: Date(timeIntervalSince1970: 0), entry: entry)
        let value = try #require(SessionSeries.points([one], metric: .e1RM).first?.value)
        #expect(abs(value - 106.667) < 0.001)
    }

    @Test func summaryHasLastBestAndChange() throws {
        let s = try #require(SessionSeries.summary([pt(100), pt(130, day: 1), pt(125, day: 2)]))
        #expect(s.last == 125)
        #expect(s.best == 130)
        #expect(s.changePercent == 25)
        #expect(s.since == Date(timeIntervalSince1970: 0))
    }

    @Test func summaryEdgeCases() throws {
        #expect(SessionSeries.summary([]) == nil)
        #expect(try #require(SessionSeries.summary([pt(80)])).changePercent == 0)
        #expect(try #require(SessionSeries.summary([pt(100), pt(90, day: 1)])).changePercent == -10)
        #expect(try #require(SessionSeries.summary([pt(8), pt(9, day: 1)])).changePercent == 13)  // 12.5 rounds away from zero
    }
}
