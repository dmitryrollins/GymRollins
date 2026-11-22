import Foundation
import GymCore

/// The strings of the Records screen, unit-aware and locale-injectable so they can be tested.
enum RecordsText {
    static func repsLabel(_ reps: Int) -> String { reps == 1 ? "1 rep" : "\(reps) reps" }

    /// "12 Oct": day then abbreviated month, as the history list reads dates.
    static func date(_ date: Date, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = "d MMM"
        return formatter.string(from: date)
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
}
