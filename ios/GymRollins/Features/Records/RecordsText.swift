import Foundation
import GymCore

/// The strings of the Records screen, unit-aware and locale-injectable so they can be tested.
enum RecordsText {
    /// What Records and Trends say when there is nothing to chart: one line for an exercise never done, another when
    /// sessions exist but none has a weighted working set (timed, cardio and bodyweight sets).
    static func noRecords(sessionCount: Int) -> String {
        sessionCount == 0 ? "No records yet. Finish a set of this exercise to start."
                          : "No records yet. Records count sets with a weight."
    }

    /// The note under the Trends stats when the chart can't draw (fewer than two points). A weight metric with no
    /// values over two or more sessions says why instead of asking for another session.
    static func trendNote(sessionCount: Int, pointCount: Int, metric: SessionMetric) -> String {
        if sessionCount >= 2, pointCount == 0, metric != .reps {
            return "No weight logged for this exercise. Reps shows each session."
        }
        return "Log another session to see a trend."
    }

    /// A value with its unit that never breaks between the number and the unit.
    static func unbroken(_ text: String) -> String { text.replacingOccurrences(of: " ", with: "\u{00A0}") }

    static func repsLabel(_ reps: Int) -> String { reps == 1 ? "1 rep" : "\(reps) reps" }

    /// Day and abbreviated month in the locale's own order ("12 Oct", "Oct 12"), formatted as the history list does.
    static func date(_ date: Date, locale: Locale = .current) -> String {
        date.formatted(Date.FormatStyle(locale: locale).day().month(.abbreviated))
    }

    /// The record set's weight in the profile's unit, using the set's own pound number when it has one.
    static func weight(_ mark: RecordMark, unit: WeightUnit) -> String {
        let set = mark.set
        let kg = set?.weightKg ?? mark.valueKg
        return "\(WeightFormatter.number(kg: kg, lb: set?.weightLb, unit: unit)) \(unit.rawValue)"
    }

    /// The e1RM or any kg value as a weight in the profile's unit.
    static func converted(kg: Double, unit: WeightUnit) -> String {
        "\(WeightFormatter.number(UnitConverter.fromKg(kg, to: unit))) \(unit.rawValue)"
    }

    /// "155 lb × 12 on 7 Sep"
    static func bestSet(_ mark: RecordMark, unit: WeightUnit, locale: Locale = .current) -> String {
        "\(weight(mark, unit: unit)) \u{00D7} \(mark.set?.reps ?? 0) on \(date(mark.date, locale: locale))"
    }

    /// "5 sets on 16 Nov"
    static func bestSession(_ mark: RecordMark, locale: Locale = .current) -> String {
        let count = mark.setCount ?? 0
        return "\(count) \(count == 1 ? "set" : "sets") on \(date(mark.date, locale: locale))"
    }

    /// A new record on the workout summary: the detail line under the exercise's name and the value at the right.
    static func summaryLine(_ record: NewRecord, unit: WeightUnit, locale: Locale = .current) -> (detail: String, value: String) {
        let mark = record.mark, previous = record.previous
        switch mark.type {
        case .e1RM:
            return ("Estimated 1RM, up from \(converted(kg: previous.valueKg, unit: unit))",
                    converted(kg: mark.valueKg, unit: unit))
        case .heaviest:
            return ("Heaviest, up from \(weight(previous, unit: unit))",
                    "\(weight(mark, unit: unit)) \u{00D7} \(mark.set?.reps ?? 0)")
        case .bestForReps(let reps):
            return ("Best weight for \(repsLabel(reps)), up from \(weight(previous, unit: unit))", weight(mark, unit: unit))
        case .bestSet:
            return ("Best set, \(weight(mark, unit: unit)) \u{00D7} \(mark.set?.reps ?? 0)",
                    WeightFormatter.volume(kg: mark.valueKg, unit: unit, locale: locale))
        case .bestSession:
            return ("Best session volume, up from \(WeightFormatter.volume(kg: previous.valueKg, unit: unit, locale: locale))",
                    WeightFormatter.volume(kg: mark.valueKg, unit: unit, locale: locale))
        }
    }

    /// "5 sessions. Best estimated 1RM 116.7 kg" for the Library's history row; just the count without an e1RM.
    static func historyRow(_ records: ExerciseRecords, unit: WeightUnit) -> String {
        let count = "\(records.sessionCount) \(records.sessionCount == 1 ? "session" : "sessions")"
        guard let best = records.mark(.e1RM) else { return count }
        return "\(count). Best estimated 1RM \(converted(kg: best.valueKg, unit: unit))"
    }
}
