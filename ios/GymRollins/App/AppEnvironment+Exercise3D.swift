import Foundation

/// Which 3D exercises to have on the phone before they are needed (those planned for the coming week), and removing
/// them all.
extension AppEnvironment {
    /// The exercises planned for today and the days after it, `days` in all: nearest day first, no duplicates. Later
    /// days are only read: this runs in the background, where neither `todaysPlan(at:)` (uses up the change stored for
    /// a date) nor `laterDay(on:)` (removes one that doesn't apply right now) may touch the owner's changes.
    func plannedExerciseIds(days: Int = 7) throws -> [String] {
        let today = try todaysPlan().plan
        let all = try routines.all()
        let schedule = try routines.schedule()
        let later = (1..<max(1, days)).map { offset in
            laterDayPlan(on: TodayDay(offset: offset).date(now: now()), routines: all, schedule: schedule).plan
        }
        var seen: Set<String> = []
        return ([today] + later).flatMap(\.exercises).map(\.exerciseId).filter { seen.insert($0).inserted }
    }

    /// Nil without 3D, as in a plain `-uiTesting` launch.
    func makeExercise3DFetchAhead() -> Exercise3DFetchAhead? {
        exercise3D.source.map { source in
            Exercise3DFetchAhead(source: source, planned: { [weak self] in
                guard let self else { throw CancellationError() }
                return try plannedExerciseIds()
            }, lowPower: { ProcessInfo.processInfo.isLowPowerModeEnabled })
        }
    }

    /// Deletes every 3D download. The week's fetching stops first, or it would go on and bring files straight back.
    func remove3DDownloads() async throws {
        exercise3DFetchAhead?.stop()
        try await exercise3D.source?.removeAll()
    }

    /// `remove3DDownloads` for "Erase all data" and a deleted account, which don't wait for it and must not fail over
    /// files that hold nothing personal.
    func erase3DDownloads() {
        Task {
            do { try await remove3DDownloads() }
            catch { Self.log.error("Remove 3D downloads failed: \(error.localizedDescription, privacy: .public)") }
        }
    }
}
