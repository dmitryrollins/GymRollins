import Foundation

/// Downloads the coming week's 3D exercises while the phone is on Wi-Fi, so they play in a gym without signal. Nothing
/// on screen waits for it and nothing reports a failure: the next run tries again.
@MainActor
final class Exercise3DFetchAhead {
    private let source: any Exercise3DSource
    private let planned: () -> [String]
    private let lowPower: () -> Bool
    private let pause: Duration
    private var current: Task<Void, Never>?

    /// `planned` is the week's exercises, nearest day first. `pause` is how long the downloads wait: the launch goes
    /// first, and a burst of plan edits ends in one run.
    init(source: any Exercise3DSource, planned: @escaping () -> [String], lowPower: @escaping () -> Bool,
         pause: Duration = .seconds(2)) {
        self.source = source
        self.planned = planned
        self.lowPower = lowPower
        self.pause = pause
    }

    /// Keeps the week's exercises and downloads what is missing. A new run replaces the one in progress.
    func run() async {
        let previous = current
        previous?.cancel()
        let task = Task { await fetch(after: previous) }
        current = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    private func fetch(after previous: Task<Void, Never>?) async {
        let ids = planned().filter { source.entry(for: $0) != nil }
        // Before the pause and in Low Power Mode too: until the store knows the week, opening any exercise could
        // evict one that is planned.
        await source.keep(Set(ids))
        do { try await Task.sleep(for: pause) } catch { return }
        // A replaced run still finishes the file it is on. Waiting for it keeps this to one exercise at a time.
        await previous?.value
        for id in ids {
            guard !Task.isCancelled, !lowPower() else { return }
            do {
                try await source.prepare(id, network: .unmeteredOnly)
            } catch is CancellationError {
                return // replaced, or the downloads were just removed: fetching on would undo that
            } catch is URLError {
                return // no Wi-Fi, so the others would fail too
            } catch {
                MediaLog.log.error("3D exercise \(id, privacy: .public) not fetched ahead: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
