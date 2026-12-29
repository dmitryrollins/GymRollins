import Foundation
import Testing
@testable import GymCore

@Suite struct RecordBookTests {
    private func workout(day: Int, exercise: String = "0025", sets: [(Double, Int)]) -> Workout {
        let start = Date(timeIntervalSince1970: 1_800_000_000).addingTimeInterval(Double(day) * 86_400)
        return Workout(startedAt: start, endedAt: start.addingTimeInterval(3_600), name: "Test", entries: [
            WorkoutEntry(exerciseId: exercise, sets: sets.map { WorkoutSet(weightKg: $0.0, reps: $0.1, done: true) }),
        ])
    }

    @Test func firstSessionSetsBestsSilently() throws {
        let first = workout(day: 0, sets: [(100, 5)])
        let book = RecordBook(workouts: [first])
        #expect(book.newRecords(in: first.id).isEmpty)
        let r = try #require(book.exercises["0025"])
        #expect(r.mark(.heaviest)?.valueKg == 100)
        #expect(r.mark(.bestForReps(5))?.valueKg == 100)
        #expect(r.mark(.bestForReps(3))?.valueKg == 100)
        #expect(r.mark(.bestForReps(8)) == nil)
        #expect(r.sessionCount == 1)
    }

    @Test func heavierSetReportsE1RMHeaviestBestSetAndSessionOnly() {
        let a = workout(day: 0, sets: [(100, 5)]), b = workout(day: 1, sets: [(105, 5)])
        let new = RecordBook(workouts: [b, a]).newRecords(in: b.id)
        #expect(new.map(\.mark.type) == [.e1RM, .heaviest, .bestSet, .bestSession])
        #expect(new[1].previous.valueKg == 100)
    }

    @Test func reportsOnlyTheLargestNewRepTarget() {
        let a = workout(day: 0, sets: [(100, 3), (90, 5), (80, 8)]), b = workout(day: 1, sets: [(95, 8)])
        #expect(RecordBook(workouts: [a, b]).newRecords(in: b.id).map(\.mark.type) == [.e1RM, .bestForReps(8), .bestSet])
    }

    @Test func warmupsUndoneAndWeightlessSetsNeverCount() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let w = Workout(startedAt: start, name: "Test", entries: [WorkoutEntry(exerciseId: "0025", sets: [
            WorkoutSet(weightKg: 200, reps: 5, done: true, warmup: true),
            WorkoutSet(weightKg: 200, reps: 5, done: false),
            WorkoutSet(weightKg: 0, reps: 20, done: true),
            WorkoutSet(weightKg: 60, reps: 5, done: true),
        ])])
        let r = try #require(RecordBook(workouts: [w]).exercises["0025"])
        #expect(r.mark(.heaviest)?.valueKg == 60)
        #expect(r.mark(.bestSet)?.valueKg == 300)
        #expect(r.mark(.bestForReps(8)) == nil)
    }

    @Test func toleranceStopsTinyDifferences() {
        let a = workout(day: 0, sets: [(100, 5)]), b = workout(day: 1, sets: [(100.005, 5)])
        #expect(RecordBook(workouts: [a, b]).newRecords(in: b.id).isEmpty)
    }

    @Test func tiesKeepTheFirstDate() throws {
        let a = workout(day: 0, sets: [(100, 5)]), b = workout(day: 3, sets: [(100, 5)])
        let r = try #require(RecordBook(workouts: [b, a]).exercises["0025"])
        #expect(r.mark(.heaviest)?.date == a.startedAt)
        #expect(r.mark(.heaviest)?.workoutId == a.id)
    }

    @Test func entriesOfOneExerciseInAWorkoutAreOneSession() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let entry = { WorkoutEntry(exerciseId: "0025", sets: [WorkoutSet(weightKg: 100, reps: 5, done: true)]) }
        let w = Workout(startedAt: start, name: "Test", entries: [entry(), entry()])
        let r = try #require(RecordBook(workouts: [w]).exercises["0025"])
        #expect(r.sessionCount == 1)
        #expect(r.mark(.bestSession)?.valueKg == 1000)
        #expect(r.mark(.bestSession)?.setCount == 2)
        #expect(r.mark(.bestSession)?.set == nil)
    }

    @Test func deletingTheRecordWorkoutHandsItBack() {
        let a = workout(day: 0, sets: [(100, 5)]), b = workout(day: 1, sets: [(110, 5)])
        #expect(RecordBook(workouts: [a, b]).exercises["0025"]?.mark(.heaviest)?.valueKg == 110)
        #expect(RecordBook(workouts: [a]).exercises["0025"]?.mark(.heaviest)?.valueKg == 100)
    }

    @Test func e1RMStepsRiseOnlyWhenTheRecordDoes() throws {
        let a = workout(day: 0, sets: [(100, 5)])   // 116.7
        let b = workout(day: 1, sets: [(100, 3)])   // 110
        let c = workout(day: 2, sets: [(70, 15), (122.5, 1)])   // 122.5
        let r = try #require(RecordBook(workouts: [a, b, c]).exercises["0025"])
        #expect(r.e1RMSteps.map(\.workoutId) == [a.id, c.id])
    }

    @Test func newInLatestMarksTheLatestSessionsNewRecords() throws {
        let a = workout(day: 0, sets: [(100, 5)]), b = workout(day: 1, sets: [(105, 5)])
        let r = try #require(RecordBook(workouts: [a, b]).exercises["0025"])
        #expect(r.newInLatest.contains(.heaviest))
        #expect(r.newInLatest.contains(.bestForReps(1)), "the 1-rep row carries New though the summary trims it")
        let first = try #require(RecordBook(workouts: [a]).exercises["0025"])
        #expect(first.newInLatest.isEmpty)
    }

    @Test func exerciseWithOnlyBodyweightSetsHasNoMarks() throws {
        let a = workout(day: 0, exercise: "pullup", sets: [(0, 10)]), b = workout(day: 1, exercise: "pullup", sets: [(0, 10)])
        let r = try #require(RecordBook(workouts: [a, b]).exercises["pullup"])
        #expect(r.marks.isEmpty)
        #expect(r.sessionCount == 2)
    }

    @Test func oneSessionExerciseHasNoNewTypes() throws {
        let a = workout(day: 0, sets: [(100, 5)])
        let r = try #require(RecordBook(workouts: [a]).exercises["0025"])
        #expect(!r.marks.isEmpty)
        #expect(r.newInLatest.isEmpty)
    }

    @Test func newInLatestIgnoresTypesSetInEarlierSessions() throws {
        let a = workout(day: 0, sets: [(100, 5)]), b = workout(day: 1, sets: [(105, 5)]), c = workout(day: 2, sets: [(60, 5)])
        let r = try #require(RecordBook(workouts: [a, b, c]).exercises["0025"])
        #expect(r.newInLatest.isEmpty)
    }

    @Test func timedExerciseHasNoRecordsEvenWithWeight() throws {
        let a = workout(day: 0, exercise: "plank", sets: [(10, 1)]), b = workout(day: 1, exercise: "plank", sets: [(15, 1)])
        let book = RecordBook(workouts: [a, b], recordsExercise: { $0 != "plank" })
        #expect(book.newRecords(in: b.id).isEmpty)
        let r = try #require(book.exercises["plank"])
        #expect(r.marks.isEmpty)
        #expect(r.newInLatest.isEmpty)
        #expect(r.sessionCount == 2)
        #expect(!RecordBook(workouts: [a, b]).newRecords(in: b.id).isEmpty, "rep-based by default")
    }

    @Test func eachSetKeepsItsOwnLargestNewRepTarget() {
        let a = workout(day: 0, sets: [(125, 1), (100, 5), (90, 8)]), b = workout(day: 1, sets: [(104, 5), (92, 8)])
        let new = RecordBook(workouts: [a, b]).newRecords(in: b.id)
        #expect(new.map(\.mark.type) == [.bestForReps(5), .bestForReps(8), .bestSet])
        #expect(new[0].mark.valueKg == 104 && new[0].previous.valueKg == 100)
        #expect(new[1].mark.valueKg == 92)
    }
}

/// Replay cost of the whole book (docs/testing/performance.md: under 50 ms). Timing tests only run with GYM_PERF=1.
@Suite struct RecordBookTimingTests {
    private func history(count: Int) -> [Workout] {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        return (0..<count).map { i in
            let start = base.addingTimeInterval(Double(i) * 86_400)
            let entries = (0..<4).map { e in
                WorkoutEntry(exerciseId: "ex\(e)", sets: (0..<3).map { s in
                    WorkoutSet(weightKg: 40 + Double((i * 7 + e * 3 + s) % 60), reps: 5 + (i + s) % 6, done: true)
                })
            }
            return Workout(startedAt: start, endedAt: start.addingTimeInterval(3_600), name: "Synthetic", entries: entries)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["GYM_PERF"] == "1"), arguments: [160, 1_000])
    func replayTime(count: Int) {
        let workouts = history(count: count)
        _ = RecordBook(workouts: workouts)
        var times: [Double] = []
        for _ in 0..<10 {
            let t0 = ContinuousClock.now
            _ = RecordBook(workouts: workouts)
            let d = ContinuousClock.now - t0
            times.append(Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1000)
        }
        times.sort()
        print("RECORDBOOK-REPLAY workouts=\(count) median_ms=\(times[5])")
    }
}
