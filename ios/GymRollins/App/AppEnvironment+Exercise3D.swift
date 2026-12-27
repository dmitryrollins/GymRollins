import Foundation

/// Which 3D exercises to have on the phone before they are needed: those planned for the coming week.
extension AppEnvironment {
    /// The exercises planned for today and the days after it, `days` in all: nearest day first, no duplicates. Later
    /// days are read with `laterDay(on:)`, because `todaysPlan(at:)` would use up the change stored for that date.
    func plannedExerciseIds(days: Int = 7) -> [String] {
        var seen: Set<String> = []
        return (0..<days).flatMap { offset -> [String] in
            do {
                let day = TodayDay(offset: offset)
                let plan = day.isToday ? try todaysPlan().plan : try laterDay(on: day.date(now: now())).plan
                return plan.exercises.map(\.exerciseId)
            } catch {
                Self.log.error("Read planned exercises failed: \(error.localizedDescription, privacy: .public)")
                return []
            }
        }.filter { seen.insert($0).inserted }
    }

    /// Nil without 3D, as in a plain `-uiTesting` launch.
    func makeExercise3DFetchAhead() -> Exercise3DFetchAhead? {
        exercise3D.source.map { source in
            Exercise3DFetchAhead(source: source, planned: { [weak self] in self?.plannedExerciseIds() ?? [] },
                                 lowPower: { ProcessInfo.processInfo.isLowPowerModeEnabled })
        }
    }
}
