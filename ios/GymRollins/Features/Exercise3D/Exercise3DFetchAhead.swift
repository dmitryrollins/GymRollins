import Foundation
import Observation

/// Downloads the coming week's 3D exercises while the phone is on Wi-Fi, so they play in a gym without signal. Nothing
/// on screen waits for it and nothing reports a failure. What stopped a run early may be over when the user comes back
/// to the app, so `resume` tries again.
@MainActor
@Observable
final class Exercise3DFetchAhead {
    private let source: any Exercise3DSource
    private let planned: () throws -> [String]
    private let lowPower: () -> Bool
    private let pause: Duration
    @ObservationIgnored private var current: Task<Void, Never>?
    /// Goes up when a run ends, however it ends, so Settings knows to count the space again.
    private(set) var runsEnded = 0
    /// What the latest run was for.
    @ObservationIgnored private var lastWeek: [String]?
    /// The latest run is still going or ended before its last exercise, and nobody stopped it.
    @ObservationIgnored private var isUnfinished = false

    /// `planned` is the week's exercises, nearest day first; a run that can't read them does nothing. `pause` is how
    /// long the downloads wait: the launch goes first, and a burst of plan edits ends in one run.
    init(source: any Exercise3DSource, planned: @escaping () throws -> [String], lowPower: @escaping () -> Bool,
         pause: Duration = .seconds(2)) {
        self.source = source
        self.planned = planned
        self.lowPower = lowPower
        self.pause = pause
    }

    /// Keeps the week's exercises and downloads what is missing. A new run replaces the one in progress.
    func run() async {
        let previous = current
        isUnfinished = true
        previous?.cancel()
        let task = Task {
            let ids = await keepWeek()
            // A replaced run still finishes the file it is on. Every run waits here, even one that is replaced itself,
            // so a burst of edits never ends in two runs downloading at once.
            await previous?.value
            if let ids { await download(ids) }
            runsEnded += 1
        }
        current = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    /// After a workout was saved, which on a rest day changes the workout Today suggests. Most saves change nothing
    /// here, and then a run in progress goes on undisturbed.
    func runIfWeekChanged() async {
        guard let ids = try? weekIds(), ids != lastWeek else { return }
        await run()
    }

    /// When the user comes back to the app: tries again if the latest run ended early, for lack of Wi-Fi for example.
    /// Waits for a run in progress first, because a download that was cut off in the background fails only now. Several
    /// returns during one run lead to one new run.
    func resume() async {
        let latest = current
        await latest?.value
        guard isUnfinished, current == latest else { return }
        await run()
    }

    /// Ends the run in progress, also during its pause or between two exercises. The next `run` starts as usual, but
    /// `resume` doesn't start one: the downloads are being removed, and coming back to the app must not undo that.
    func stop() {
        isUnfinished = false
        current?.cancel()
    }

    private func weekIds() throws -> [String] { try planned().filter { source.entry(for: $0) != nil } }

    /// Before the pause and in Low Power Mode too: until the store knows the week, opening any exercise could evict
    /// one that is planned. Nil when the plan can't be read: an empty week would end the protection of everything.
    private func keepWeek() async -> [String]? {
        do {
            let ids = try weekIds()
            lastWeek = ids
            await source.keep(Set(ids))
            return ids
        } catch {
            MediaLog.log.error("Planned 3D exercises not read: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func download(_ ids: [String]) async {
        do { try await Task.sleep(for: pause) } catch { return }
        for id in ids {
            guard !Task.isCancelled, !lowPower() else { return }
            do {
                try await source.prepare(id, network: .unmeteredOnly)
            } catch is CancellationError {
                return // replaced or stopped, or the downloads were just removed: fetching on would undo that
            } catch is URLError {
                return // no Wi-Fi, so the others would fail too
            } catch {
                MediaLog.log.error("3D exercise \(id, privacy: .public) not fetched ahead: \(error.localizedDescription, privacy: .public)")
            }
        }
        // Also with a bad file on the way: trying that one on every return would download it over and over. A replaced
        // run may get here on its last file, and must not speak for the new one.
        if !Task.isCancelled { isUnfinished = false }
    }
}
