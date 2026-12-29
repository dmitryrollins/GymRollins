import Foundation
import GymCore
import Testing
@testable import GymRollins

/// Fetching the coming week's 3D exercises: which ones, in what order, and when it stops. The seed's Saturday 26 Sep
/// trains Push + Arms, as does Monday; Wednesday is Pull and Friday Upper.
@MainActor
@Suite struct Exercise3DFetchAheadTests {
    // MARK: What is planned

    private func makeEnv(_ source: (any Exercise3DSource)? = nil,
                         now: String = "2026-09-26T09:00:00Z") throws -> AppEnvironment {
        let defaults = try #require(UserDefaults(suiteName: "Exercise3DFetchAheadTests.\(UUID())"))
        return try AppEnvironment(options: LaunchOptions(arguments: ["-uiTesting", "-fixedNow", now]),
                                  defaults: defaults,
                                  exercise3D: source.map { Exercise3DService(source: $0, player: .standIn) })
    }

    private func date(_ offset: Int, _ env: AppEnvironment) -> Date { TodayDay(offset: offset).date(now: env.now()) }

    private func add(_ exerciseId: String, onDay offset: Int, _ env: AppEnvironment) throws {
        let day = try env.laterDay(on: date(offset, env))
        env.laterDaySaver(on: date(offset, env), scheduled: day.scheduled?.id)
            .save(day.plan.adding([RoutineExercise(exerciseId: exerciseId, sets: 3, reps: 10)]))
    }

    @Test func theWeekIsNearestDayFirstWithoutDuplicates() throws {
        let env = try makeEnv()
        try add("0043", onDay: 2, env)
        let push = ["0025", "0314", "0319", "0155", "0194", "0313", "0070"]
        let pull = ["0198", "0861", "0541", "0203", "0603", "0201"]
        let upper = ["0405", "0334", "0215", "0030", "0251"]
        #expect(try env.plannedExerciseIds() == push + ["0043"] + pull + upper)
        #expect(try env.plannedExerciseIds(days: 1) == push)
    }

    @Test func theWeekEndsAfterTheSixthLaterDay() throws {
        let env = try makeEnv()
        try add("0739", onDay: 6, env)
        try add("0043", onDay: 7, env)
        #expect(try env.plannedExerciseIds().contains("0739"))
        #expect(try !env.plannedExerciseIds().contains("0043"))
    }

    @Test func readingTheWeekTakesNothing() throws {
        let env = try makeEnv()
        let pull = try #require(try env.routines.all().first { $0.name.hasPrefix("Pull") })
        let monday = TodayPlan.dayKey(date(2, env))
        PlannedSwitchStore(defaults: env.defaults).set(pull.id, on: monday)
        try add("0043", onDay: 4, env)
        let revision = env.laterDayRevision
        #expect(try env.plannedExerciseIds().contains("0043"))
        #expect(PlannedSwitchStore(defaults: env.defaults).all()[monday] == pull.id)
        #expect(LaterDayPlanStore(defaults: env.defaults).days() == [TodayPlan.dayKey(date(4, env))])
        #expect(env.laterDayRevision == revision, "reading must not start another run")
    }

    /// A change that doesn't apply right now comes back when the week does, so a run in between must leave it alone.
    @Test func readingTheWeekLeavesAChangeThatDoesNotApplyNow() throws {
        let env = try makeEnv()
        let monday = try env.laterDay(on: date(2, env))
        let push = try #require(monday.scheduled)
        let pull = try #require(try env.routines.all().first { $0.name.hasPrefix("Pull") })
        try add("0043", onDay: 2, env)

        try env.routines.setSchedule(weekday: 1, routineId: pull.id)
        #expect(try !env.plannedExerciseIds().contains("0043"), "the change belongs to the other workout")
        try env.routines.setSchedule(weekday: 1, routineId: push.id)
        #expect(try env.plannedExerciseIds().contains("0043"))
        #expect(try env.laterDay(on: date(2, env)).changed)
    }

    @Test func aPlainUITestLaunchFetchesNothing() throws {
        #expect(try makeEnv().exercise3DFetchAhead == nil)
    }

    // MARK: Fetching

    private enum Event: Equatable {
        case keep(Set<String>)
        case prepare(String, Exercise3DNetwork)
        case removeAll
    }

    /// Has a 3D version of every exercise except "none". Like the store, a held download ends before its cancelled
    /// caller does.
    private actor FakeSource: Exercise3DSource {
        private(set) var events: [Event] = []
        private(set) var mostAtOnce = 0
        private var atOnce = 0
        private var failures: [String: any Error]
        private let ignoresCancellation: Bool
        private let removalFails: Bool
        private var held: Set<String>
        private var waiting: [CheckedContinuation<Void, Never>] = []

        init(failures: [String: any Error] = [:], holding held: Set<String> = [],
             ignoringCancellation: Bool = false, removalFails: Bool = false) {
            self.removalFails = removalFails
            self.failures = failures
            self.ignoresCancellation = ignoringCancellation
            self.held = held
        }

        var prepared: [String] {
            events.compactMap { if case .prepare(let id, _) = $0 { id } else { nil } }
        }

        func endFailures() { failures = [:] }

        func release() {
            held = []
            waiting.forEach { $0.resume() }
            waiting = []
        }

        nonisolated func entry(for exerciseId: String) -> Exercise3DEntry? {
            guard exerciseId != "none" else { return nil }
            return Exercise3DEntry(id: exerciseId, name: exerciseId, frames: 1, fps: 30, muscles: [], mistakes: [])
        }

        nonisolated func readyFolder(for exerciseId: String) -> URL? { nil }

        func prepare(_ exerciseId: String, network: Exercise3DNetwork) async throws -> URL {
            events.append(.prepare(exerciseId, network))
            atOnce += 1
            mostAtOnce = max(mostAtOnce, atOnce)
            defer { atOnce -= 1 }
            if held.contains(exerciseId) { await withCheckedContinuation { waiting.append($0) } }
            if !ignoresCancellation { try Task.checkCancellation() }
            if let failure = failures[exerciseId] { throw failure }
            return URL(filePath: "/3d")
        }

        func keep(_ exerciseIds: Set<String>) async { events.append(.keep(exerciseIds)) }
        func removeDamagedFiles(of exerciseId: String) async {}
        func usedBytes() async -> Int { 0 }
        func removeAll() async throws {
            events.append(.removeAll)
            if removalFails { throw CocoaError(.fileWriteNoPermission) }
        }
    }

    @MainActor private final class Plan {
        var ids: [String]
        init(_ ids: [String]) { self.ids = ids }
    }

    private func fetchAhead(_ source: FakeSource, _ ids: [String], lowPower: Bool = false) -> Exercise3DFetchAhead {
        Exercise3DFetchAhead(source: source, planned: { ids }, lowPower: { lowPower }, pause: .zero)
    }

    private func wait(_ what: Comment, until condition: () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while await !condition() {
            try #require(ContinuousClock.now < deadline, what)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func keepsTheWeekThenFetchesInOrderOnWiFiOnly() async {
        let source = FakeSource()
        await fetchAhead(source, ["b", "none", "a", "c"]).run()
        #expect(await source.events == [.keep(["a", "b", "c"]), .prepare("b", .unmeteredOnly),
                                        .prepare("a", .unmeteredOnly), .prepare("c", .unmeteredOnly)])
        #expect(await source.mostAtOnce == 1)
    }

    @Test func oneBadFileDoesNotStopTheRest() async {
        let source = FakeSource(failures: ["a": Exercise3DError.wrongContent("clips/a.bin")])
        await fetchAhead(source, ["a", "b"]).run()
        #expect(await source.prepared == ["a", "b"])
    }

    /// No Wi-Fi, or the downloads were just removed: the rest would fail too, or undo the removal.
    @Test(arguments: [URLError(.notConnectedToInternet), CancellationError()] as [any Error])
    func aLostConnectionOrARemovalStopsIt(_ error: any Error) async {
        let source = FakeSource(failures: ["b": error])
        await fetchAhead(source, ["a", "b", "c"]).run()
        #expect(await source.prepared == ["a", "b"])
    }

    @Test func lowPowerModeOnlyKeeps() async {
        let source = FakeSource()
        await fetchAhead(source, ["a", "b"], lowPower: true).run()
        #expect(await source.events == [.keep(["a", "b"])])
    }

    @Test func theWeekIsKeptBeforeThePause() async throws {
        let source = FakeSource()
        let ahead = Exercise3DFetchAhead(source: source, planned: { ["a"] }, lowPower: { false }, pause: .seconds(600))
        let run = Task { await ahead.run() }
        try await wait("keep doesn't wait") { await source.events == [.keep(["a"])] }
        run.cancel()
        await run.value
        #expect(await source.prepared.isEmpty, "leaving during the pause downloads nothing")
    }

    @Test func aNewRunReplacesTheOneInProgress() async throws {
        let source = FakeSource(holding: ["a"])
        let plan = Plan(["a", "b"])
        let ahead = Exercise3DFetchAhead(source: source, planned: { plan.ids }, lowPower: { false }, pause: .zero)
        let first = Task { await ahead.run() }
        try await wait("the first run downloads") { await source.prepared == ["a"] }
        plan.ids = ["c", "a"]
        let second = Task { await ahead.run() }
        try await wait("the new week is kept at once") { await source.events.contains(.keep(["a", "c"])) }
        await source.release()
        await first.value
        await second.value
        #expect(await source.prepared == ["a", "c", "a"], "b is no longer planned")
        #expect(await source.mostAtOnce == 1)
    }

    /// A burst of edits: the run in the middle is replaced during its pause, while the first is still on a file.
    @Test func theThirdRunAlsoWaitsForTheFirst() async throws {
        let source = FakeSource(holding: ["a"])
        let plan = Plan(["a"])
        let ahead = Exercise3DFetchAhead(source: source, planned: { plan.ids }, lowPower: { false },
                                         pause: .milliseconds(200))
        let first = Task { await ahead.run() }
        try await wait("the first run downloads") { await source.prepared == ["a"] }
        plan.ids = ["b"]
        let second = Task { await ahead.run() }
        try await wait("the second run pauses") { await source.events.contains(.keep(["b"])) }
        plan.ids = ["c"]
        let third = Task { await ahead.run() }
        try await wait("the third run pauses") { await source.events.contains(.keep(["c"])) }
        try await Task.sleep(for: .milliseconds(600)) // well past the pause: only the first run holds it back
        #expect(await source.prepared == ["a"])
        await source.release()
        for run in [first, second, third] { await run.value }
        #expect(await source.prepared == ["a", "c"])
        #expect(await source.mostAtOnce == 1)
    }

    /// An empty week would end the protection of everything on the phone.
    @Test func aWeekThatCannotBeReadChangesNothing() async {
        let source = FakeSource()
        await Exercise3DFetchAhead(source: source, planned: { throw CocoaError(.fileReadUnknown) },
                                   lowPower: { false }, pause: .zero).run()
        #expect(await source.events.isEmpty)
    }

    // MARK: After a workout is saved

    @Test func theSameWeekIsNotFetchedAgain() async throws {
        let source = FakeSource(holding: ["a"])
        let plan = Plan(["a", "b"])
        let ahead = Exercise3DFetchAhead(source: source, planned: { plan.ids }, lowPower: { false }, pause: .zero)
        let run = Task { await ahead.run() }
        try await wait("the run downloads") { await source.prepared == ["a"] }
        await ahead.runIfWeekChanged()
        plan.ids = ["a", "none", "b"]
        await ahead.runIfWeekChanged() // the new one has no 3D version
        await source.release()
        await run.value
        #expect(await source.events == [.keep(["a", "b"]), .prepare("a", .unmeteredOnly), .prepare("b", .unmeteredOnly)],
                "the run in progress went on")
    }

    @Test func aChangedWeekIsFetched() async {
        let source = FakeSource()
        let plan = Plan(["a"])
        let ahead = Exercise3DFetchAhead(source: source, planned: { plan.ids }, lowPower: { false }, pause: .zero)
        await ahead.run()
        plan.ids = ["b", "a"]
        await ahead.runIfWeekChanged()
        #expect(await source.prepared == ["a", "b", "a"])
        #expect(ahead.runsEnded == 2)
    }

    /// The seed's Sunday is a rest day: Today suggests the workout trained longest ago.
    @Test func savingAWorkoutOnARestDayChangesTheWeek() async throws {
        let source = FakeSource()
        let env = try makeEnv(source, now: "2026-09-27T09:00:00Z")
        let ahead = try #require(env.exercise3DFetchAhead)
        await ahead.run()
        let keeps = await source.events.filter { if case .keep = $0 { true } else { false } }.count
        let suggested = try #require(try env.todaysPlan().plan.routineToStart)
        try env.workouts.save(Workout(startedAt: env.now().addingTimeInterval(-60), endedAt: env.now(),
                                      routineId: suggested.id, name: suggested.name))
        let next = try #require(try env.plannedExerciseIds().first)
        await ahead.runIfWeekChanged()
        #expect(await source.events.filter { if case .keep = $0 { true } else { false } }.count == keeps + 1)
        #expect(await source.prepared.contains(next))
        #expect(try env.todaysPlan().plan.routineToStart?.id != suggested.id)
    }

    // MARK: Returning to the app

    @MainActor private final class Power {
        var isLow = true
    }

    @Test func aRunWithoutWiFiGoesOnAfterAReturn() async {
        let source = FakeSource(failures: ["b": URLError(.notConnectedToInternet)])
        let ahead = fetchAhead(source, ["a", "b", "c"])
        await ahead.run()
        #expect(await source.prepared == ["a", "b"])
        await source.endFailures()
        await ahead.resume()
        #expect(await source.prepared == ["a", "b", "a", "b", "c"])
        await ahead.resume()
        #expect(await source.prepared.count == 5, "this run was complete")
    }

    @Test func aRunInLowPowerModeGoesOnAfterAReturn() async {
        let source = FakeSource()
        let power = Power()
        let ahead = Exercise3DFetchAhead(source: source, planned: { ["a", "b"] }, lowPower: { power.isLow },
                                         pause: .zero)
        await ahead.run()
        #expect(await source.prepared.isEmpty)
        power.isLow = false
        await ahead.resume()
        #expect(await source.prepared == ["a", "b"])
    }

    /// A file that is bad for good must not be downloaded again on every return.
    @Test(arguments: [nil, Exercise3DError.wrongContent("clips/a.bin"), .badResponse(404)])
    func aCompleteRunIsNotRepeated(_ badFile: Exercise3DError?) async {
        let source = FakeSource(failures: badFile.map { ["a": $0] } ?? [:])
        let ahead = fetchAhead(source, ["a", "b"])
        await ahead.run()
        await ahead.resume()
        #expect(await source.events == [.keep(["a", "b"]), .prepare("a", .unmeteredOnly), .prepare("b", .unmeteredOnly)])
    }

    /// The first run belongs to the launch, which starts it itself.
    @Test func aReturnBeforeTheFirstRunStartsNothing() async {
        let source = FakeSource()
        await fetchAhead(source, ["a"]).resume()
        #expect(await source.events.isEmpty)
    }

    @Test func aReturnLeavesARunInProgressAlone() async throws {
        let source = FakeSource(holding: ["a"])
        let ahead = fetchAhead(source, ["a", "b"])
        let run = Task { await ahead.run() }
        try await wait("the run downloads") { await source.prepared == ["a"] }
        let back = Task { await ahead.resume() }
        try await Task.sleep(for: .milliseconds(50))
        await source.release()
        await run.value
        await back.value
        #expect(await source.events == [.keep(["a", "b"]), .prepare("a", .unmeteredOnly), .prepare("b", .unmeteredOnly)])
    }

    /// A download the system cut off in the background reports it only once the app is back.
    @Test func aRunThatFailsJustAfterTheReturnIsTriedOnceMore() async throws {
        let source = FakeSource(failures: ["b": URLError(.networkConnectionLost)], holding: ["b"])
        let ahead = fetchAhead(source, ["a", "b"])
        let run = Task { await ahead.run() }
        try await wait("the run downloads") { await source.prepared == ["a", "b"] }
        let returns = [Task { await ahead.resume() }, Task { await ahead.resume() }]
        try await Task.sleep(for: .milliseconds(50))
        await source.release()
        await run.value
        for back in returns { await back.value }
        #expect(await source.prepared == ["a", "b", "a", "b"], "one attempt, also after two returns")
        #expect(await source.mostAtOnce == 1)
    }

    @Test func aStoppedRunIsNotRepeated() async throws {
        let source = FakeSource(holding: ["a"])
        let ahead = fetchAhead(source, ["a", "b"])
        let run = Task { await ahead.run() }
        try await wait("the run downloads") { await source.prepared == ["a"] }
        ahead.stop()
        let back = Task { await ahead.resume() }
        await source.release()
        await run.value
        await back.value
        await ahead.resume()
        #expect(await source.prepared == ["a"])
    }

    /// The downloads were removed hours after a run without Wi-Fi.
    @Test func aStopAfterAFailedRunEndsTheRetries() async {
        let source = FakeSource(failures: ["a": URLError(.notConnectedToInternet)])
        let ahead = fetchAhead(source, ["a"])
        await ahead.run()
        ahead.stop()
        await source.endFailures()
        await ahead.resume()
        #expect(await source.prepared == ["a"])
    }

    // MARK: Removing the downloads

    @Test func stoppingDuringThePauseDownloadsNothing() async throws {
        let source = FakeSource()
        let ahead = Exercise3DFetchAhead(source: source, planned: { ["a"] }, lowPower: { false }, pause: .seconds(1))
        let run = Task { await ahead.run() }
        try await wait("the run pauses") { await source.events == [.keep(["a"])] }
        ahead.stop()
        #expect(ahead.runsEnded == 0)
        await run.value
        #expect(await source.prepared.isEmpty)
        #expect(ahead.runsEnded == 1, "Settings counts the space again")
    }

    /// The file it was on arrives after all, so only the stop can keep it from going on to the next exercise.
    @Test func stoppingBetweenTwoExercisesLeavesTheRest() async throws {
        let source = FakeSource(holding: ["a"], ignoringCancellation: true)
        let ahead = fetchAhead(source, ["a", "b"])
        let run = Task { await ahead.run() }
        try await wait("the run downloads") { await source.prepared == ["a"] }
        ahead.stop()
        await source.release()
        await run.value
        #expect(await source.prepared == ["a"])
    }

    @Test func fetchingStartsAgainAfterAStop() async {
        let source = FakeSource()
        let ahead = fetchAhead(source, ["a"])
        ahead.stop() // nothing to stop yet
        await ahead.run()
        #expect(await source.prepared == ["a"])
    }

    /// Settings and "Erase all data" both have to stop the launch's run, or it would put the files straight back.
    @Test(arguments: [false, true]) func removingTheDownloadsStopsTheRun(erasing: Bool) async throws {
        let source = FakeSource()
        let env = try makeEnv(source)
        let run = Task { await env.exercise3DFetchAhead?.run() }
        try await wait("the run pauses") { await !source.events.isEmpty }
        if erasing { try env.eraseAllLocalData() } else { try await env.remove3DDownloads() }
        await run.value
        try await wait("the downloads are removed") { await source.events.last == .removeAll }
        await env.exercise3DFetchAhead?.resume()
        #expect(await source.events.last == .removeAll, "returning to the app doesn't undo the removal")
        #expect(await source.prepared.isEmpty)
    }

    /// Files that can't be removed hold nothing personal, so they never fail the deletion.
    @Test(arguments: [false, true]) func deletingTheAccountRemovesTheDownloads(removalFails: Bool) async throws {
        let source = FakeSource(removalFails: removalFails)
        let env = try makeEnv(source)
        var removedTooSoon = false
        env.sync.deleteOnServer = { _ in removedTooSoon = await source.events.contains(.removeAll) }
        let run = Task { await env.exercise3DFetchAhead?.run() }
        try await wait("the run pauses") { await !source.events.isEmpty }
        try await env.sync.deleteAccount()
        await run.value
        try await wait("the downloads are removed") { await source.events.last == .removeAll }
        #expect(!removedTooSoon)
        #expect(await source.prepared.isEmpty)
    }

    @Test func aRefusedAccountDeletionKeepsTheDownloads() async throws {
        let source = FakeSource()
        let env = try makeEnv(source)
        env.sync.deleteOnServer = { _ in throw URLError(.badServerResponse) }
        let run = Task { await env.exercise3DFetchAhead?.run() }
        try await wait("the run pauses") { await !source.events.isEmpty }
        await #expect(throws: URLError.self) { try await env.sync.deleteAccount() }
        await run.value
        #expect(await !source.prepared.isEmpty, "the fetching went on")
        #expect(await !source.events.contains(.removeAll))
    }

    @Test func signingOutKeepsTheDownloads() async throws {
        let source = FakeSource()
        let env = try makeEnv(source)
        try await env.sync.signOutAndRemoveLocalData()
        try await Task.sleep(for: .milliseconds(100))
        #expect(await source.events.isEmpty)
    }
}
