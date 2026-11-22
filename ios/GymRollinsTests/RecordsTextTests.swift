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
}
