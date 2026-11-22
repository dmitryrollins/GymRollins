import Foundation
import GymCore
import GymData

extension AppEnvironment {
    /// Every exercise's records, made from the whole finished history (imports and synced workouts included). Rebuilt
    /// only when the stored data changes (`InsightsMemo.DataKey`), as building it reads every workout. Falls back to an
    /// empty book (logged, not kept) if the store fails.
    func recordBook() -> RecordBook {
        let key = insightsDataKey()
        if let key, let memo = insightsMemo.records, memo.key == key { return memo.value }
        do {
            let book = RecordBook(workouts: try workouts.finished(since: .distantPast))
            if let key { insightsMemo.records = (key, book) }
            return book
        } catch {
            Self.log.error("Record book load failed: \(error.localizedDescription, privacy: .public)")
            return RecordBook(workouts: [])
        }
    }
}
