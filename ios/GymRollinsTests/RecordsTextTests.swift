import Foundation
import GymCore
import Testing
@testable import GymRollins

@Suite struct RecordsTextTests {
    private static let locale = Locale(identifier: "en_GB")
    /// 7 Sep 2026, noon UTC: the same calendar day in every time zone the tests may run in.
    private static let date = Date(timeIntervalSince1970: 1_788_782_400)

    /// A mark made the real way: a book replayed from one workout on `date`.
    private func marks(_ sets: [WorkoutSet]) -> ExerciseRecords {
        let workout = Workout(startedAt: Self.date, name: "Push", entries: [WorkoutEntry(exerciseId: "bench", sets: sets)])
        return RecordBook(workouts: [workout]).exercises["bench"]!
    }

    @Test func repsLabelIsSingularForOne() {
        #expect(RecordsText.repsLabel(1) == "1 rep")
        #expect(RecordsText.repsLabel(8) == "8 reps")
    }

    @Test func bestSetReadsWeightRepsAndDate() throws {
        let kg = UnitConverter.toKg(155, from: .lb)
        let set = WorkoutSet(weightKg: kg, weightLb: 155, reps: 12, done: true)
        let m = try #require(marks([set]).mark(.bestSet))
        #expect(RecordsText.bestSet(m, unit: .lb, locale: Self.locale) == "155 lb \u{00D7} 12 on 7 Sep")
    }

    @Test func dateFollowsTheLocalesOrder() {
        #expect(RecordsText.date(Self.date, locale: Locale(identifier: "en_US")) == "Sep 7")
        #expect(RecordsText.date(Self.date, locale: Locale(identifier: "en_GB")) == "7 Sep")
    }

    @Test func bestSessionCountsSets() throws {
        let five = (0..<5).map { _ in WorkoutSet(weightKg: 100, reps: 8, done: true) }
        let m = try #require(marks(five).mark(.bestSession))
        #expect(RecordsText.bestSession(m, locale: Self.locale) == "5 sets on 7 Sep")
        let one = try #require(marks([WorkoutSet(weightKg: 100, reps: 8, done: true)]).mark(.bestSession))
        #expect(RecordsText.bestSession(one, locale: Self.locale) == "1 set on 7 Sep")
    }

    @Test func weightFollowsTheProfileUnit() throws {
        let set = WorkoutSet(weightKg: 100, reps: 5, done: true)
        let m = try #require(marks([set]).mark(.heaviest))
        #expect(RecordsText.weight(m, unit: .kg) == "100 kg")
        #expect(RecordsText.weight(m, unit: .lb) == "220.5 lb")
    }

    /// The new record of `type` made by a second workout over a first, replayed the real way.
    private func newRecord(_ type: RecordType, before: [WorkoutSet], after: [WorkoutSet],
                           line: UInt = #line) throws -> NewRecord {
        let first = Workout(startedAt: Self.date, name: "A", entries: [WorkoutEntry(exerciseId: "bench", sets: before)])
        let second = Workout(startedAt: Self.date.addingTimeInterval(86_400), name: "B",
                             entries: [WorkoutEntry(exerciseId: "bench", sets: after)])
        let records = RecordBook(workouts: [first, second]).newRecords(in: second.id)
        return try #require(records.first { $0.mark.type == type },
                            "no \(type) in \(records.map(\.mark.type))",
                            sourceLocation: SourceLocation(fileID: #fileID, filePath: #filePath, line: Int(line), column: 1))
    }

    private func set(_ kg: Double, _ reps: Int, lb: Double? = nil) -> WorkoutSet {
        WorkoutSet(weightKg: kg, weightLb: lb, reps: reps, done: true)
    }

    @Test func summaryLines() throws {
        let us = Locale(identifier: "en_US")
        // 100 kg x 3 is a 110 kg e1RM; 100 kg x 5 is 116.67.
        let e1rm = try newRecord(.e1RM, before: [set(100, 3)], after: [set(100, 5)])
        let kg = RecordsText.summaryLine(e1rm, unit: .kg, locale: us)
        #expect(kg.detail == "Estimated 1RM, up from 110 kg")
        #expect(kg.value == "116.7 kg")

        let lb200 = UnitConverter.toKg(200, from: .lb), lb205 = UnitConverter.toKg(205, from: .lb)
        // A heavier triple stays put, so the 5-rep best is not just the new heaviest set (which the book hides).
        let lb215 = UnitConverter.toKg(215, from: .lb)
        let forReps = try newRecord(.bestForReps(5), before: [set(lb200, 5, lb: 200), set(lb215, 3, lb: 215)],
                                    after: [set(lb205, 5, lb: 205), set(lb215, 3, lb: 215)])
        let reps = RecordsText.summaryLine(forReps, unit: .lb, locale: us)
        #expect(reps.detail == "Best weight for 5 reps, up from 200 lb")
        #expect(reps.value == "205 lb")

        let heaviest = try newRecord(.heaviest, before: [set(lb200, 5, lb: 200)], after: [set(lb205, 3, lb: 205)])
        let heavy = RecordsText.summaryLine(heaviest, unit: .lb, locale: us)
        #expect(heavy.detail == "Heaviest, up from 200 lb")
        #expect(heavy.value == "205 lb \u{00D7} 3")

        let bestSet = try newRecord(.bestSet, before: [set(100, 5)], after: [set(100, 8)])
        let setLine = RecordsText.summaryLine(bestSet, unit: .kg, locale: us)
        #expect(setLine.detail == "Best set, 100 kg \u{00D7} 8")
        #expect(setLine.value == "800 kg")

        let session = try newRecord(.bestSession, before: [set(118, 10)], after: [set(125.1, 10)])
        let total = RecordsText.summaryLine(session, unit: .lb, locale: us)
        #expect(total.detail == "Best session volume, up from 2,601 lb")
        #expect(total.value == "2,758 lb")
    }

    @Test func recordsEmptyTextTellsNeverDoneFromNoWeight() {
        #expect(RecordsText.noRecords(sessionCount: 0) == "No records yet. Finish a set of this exercise to start.")
        #expect(RecordsText.noRecords(sessionCount: 3) == "No records yet. Records count sets with a weight.")
    }

    @Test func trendNoteSaysWhyThereIsNoWeightLine() {
        let noWeight = "No weight logged for this exercise. Reps shows each session."
        let another = "Log another session to see a trend."
        for metric in [SessionMetric.e1RM, .weight, .volume] {
            #expect(RecordsText.trendNote(sessionCount: 3, pointCount: 0, metric: metric) == noWeight)
            #expect(RecordsText.trendNote(sessionCount: 1, pointCount: 0, metric: metric) == another)
            #expect(RecordsText.trendNote(sessionCount: 3, pointCount: 1, metric: metric) == another)
        }
        #expect(RecordsText.trendNote(sessionCount: 3, pointCount: 0, metric: .reps) == another)
    }

    @Test func onlyWeightLinesLeaveOutZero() {
        #expect(!ExerciseTrendsCard.yIncludesZero(.e1RM))
        #expect(!ExerciseTrendsCard.yIncludesZero(.weight))
        #expect(ExerciseTrendsCard.yIncludesZero(.volume))
        #expect(ExerciseTrendsCard.yIncludesZero(.reps))
    }

    @Test func unbrokenKeepsNumberAndUnitTogether() {
        #expect(RecordsText.unbroken("206.7 lb") == "206.7\u{00A0}lb")
    }
}
