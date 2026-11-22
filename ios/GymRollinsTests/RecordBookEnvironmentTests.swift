import Foundation
import GymCore
import GymData
import Testing
@testable import GymRollins

/// The app's record book is made from the whole finished history and reused until the data changes.
@MainActor
@Suite struct RecordBookEnvironmentTests {
    private func makeEnv() throws -> AppEnvironment {
        try AppEnvironment(options: LaunchOptions(arguments: ["-uiTesting", "-fakeHealth", "-fixedNow",
                                                             "2026-09-26T09:00:00Z"]))
    }

    private func imported(day: Int, kg: Double) -> Workout {
        let start = Date(timeIntervalSince1970: 1_800_000_000).addingTimeInterval(Double(day) * 86_400)
        return Workout(startedAt: start, endedAt: start.addingTimeInterval(3_600), name: "Imported",
                       entries: [WorkoutEntry(exerciseId: "0025", sets: [WorkoutSet(weightKg: kg, reps: 5, done: true)])],
                       source: .import)
    }

    @Test func recordBookSeesImportedWorkouts() throws {
        let env = try makeEnv()
        let first = imported(day: 0, kg: 100), second = imported(day: 1, kg: 105)
        try env.workouts.save(first)
        try env.workouts.save(second)
        #expect(!env.recordBook().newRecords(in: second.id).isEmpty)
    }

    @Test func recordBookRebuildsAfterADelete() throws {
        let env = try makeEnv()
        let first = imported(day: 0, kg: 100), second = imported(day: 1, kg: 105)
        try env.workouts.save(first)
        try env.workouts.save(second)
        #expect(env.recordBook().exercises["0025"]?.mark(.heaviest)?.valueKg == 105)
        try env.workouts.delete(second.id)
        env.dataChanged()
        #expect(env.recordBook().exercises["0025"]?.mark(.heaviest)?.valueKg == 100)
    }

    @Test func recordBookIsReusedWhileNothingChanged() throws {
        let env = try makeEnv()
        try env.workouts.save(imported(day: 0, kg: 100))
        let first = env.recordBook()
        let key = try #require(env.insightsMemo.records?.key)
        let second = env.recordBook()
        #expect(first == second)
        #expect(env.insightsMemo.records?.key == key)
    }
}
