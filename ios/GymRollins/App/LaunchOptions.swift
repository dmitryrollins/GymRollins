import Foundation
import GymCore

/// Where sync talks to, decided at launch.
enum SyncBackend: Equatable {
    /// No auth, no network: the default for `-uiTesting`, so UI tests stay hermetic.
    case disabled
    /// The API from Info.plist's `API_URL` (in DEBUG, an `API_URL` environment variable wins).
    case configured
    /// DEBUG/UI-test only (`-uiTesting -uiTestingBackend local`): like `configured`, but the session is kept in a
    /// test-only store that `-resetStore` wipes, so a relaunch can simulate a fresh install.
    case uiTestLocal
    /// DEBUG/UI-test only (`-seedConflict`): an in-process fake server that reports the first pushed workout as
    /// edited on another device, for the conflict UI (no auth, no network).
    case seededConflict
}

/// Launch arguments used by UI tests and debug runs.
struct LaunchOptions {
    /// In-memory store (fresh every launch).
    let inMemory: Bool
    /// Seed the sample split if the store is empty.
    let seedSample: Bool
    /// Fixed "now" for deterministic UI tests (ISO 8601), e.g. -fixedNow 2026-09-26T09:00:00Z
    let fixedNow: Date?
    /// UI tests that relaunch need a store that survives the process: -diskStore uses a file in tmp.
    let diskStoreURL: URL?
    /// Delete the disk store before opening (first launch of a test).
    let resetStore: Bool
    /// DEBUG/UI-test only (`-seedHistory`): seeds the sample past workouts, for Log/History/progression tests.
    let seedHistory: Bool
    /// DEBUG/UI-test only: seeds 5 weekly weigh-ins (76.0 → 76.8 kg) ending on `fixedNow`, for
    /// screenshots and manual QA of the Body tab's chart and trend with sample data.
    let seedBodyweight: Bool
    /// DEBUG/UI-test only: seeds one extra workout with a timed (plank) set, for testing the
    /// detail screen's time-mode display/edit without disturbing `-seedHistory`'s fixed shape.
    let seedPlank: Bool
    /// DEBUG/UI-test only: seeds `largeHistoryCount` synthetic workouts, for testing Log's pagination and for
    /// scroll performance (`-seedLargeHistory -largeHistoryCount 150`).
    let seedLargeHistory: Bool
    /// DEBUG only: `-largeHistoryCount N` (default 60, clamped to 1…1000).
    let largeHistoryCount: Int
    /// DEBUG/UI-test only (`-seedProposal`): inserts a pending Claude proposal (ankle-rest style) on the seeded
    /// routines, for the proposal review UI tests.
    let seedProposal: Bool
    /// DEBUG/UI-test only (`-seedTodayProposal`): a pending proposal that adds "Home · KB Upper" and picks it for
    /// today (`today` change), for the one-off-session UI test.
    let seedTodayProposal: Bool
    /// DEBUG/UI-test only (`-seedKgPlanWeight`): Push's bench is planned at 20.3 kg with no pound number, as an agent
    /// sent it before plan 38, for the plan weight cleanup's UI test (`DebugPlanWeightSeed`).
    let seedKgPlanWeight: Bool
    /// DEBUG/UI-test only (`-seedInsights`): six weeks of split workouts ending this Friday, for the recovery
    /// map, weekly sets and streak screens (`DebugInsightsSeed`).
    let seedInsights: Bool
    /// DEBUG/UI-test only (`-seedStrength`): sex/birth year on the profile, a weigh-in and squat/bench/deadlift
    /// sessions, for the strength-level screens (`DebugStrengthSeed`).
    let seedStrength: Bool
    /// DEBUG/UI-test only (`-seedLimitsDue`): the seeded injury note ended yesterday, so Today shows the check-in card.
    let seedLimitsDue: Bool
    /// DEBUG/UI-test only (`-forgetSession`): drops the stored auth session but keeps the local data, like a
    /// session revoked elsewhere.
    let forgetSession: Bool
    /// Where sync talks to (see `SyncBackend`).
    let syncBackend: SyncBackend
    /// DEBUG only: `GYM_SIMULATE_OFFLINE=1` in the environment makes every sync request fail as offline.
    let simulateOffline: Bool
    /// The process environment (DEBUG builds read `API_URL` and `PHOTO_HOSTING` from it).
    let environment: [String: String]
    /// `-uiTesting`: also used to default onboarding to already-complete, so the existing app UI test suite
    /// (which doesn't expect the onboarding flow) keeps working.
    let uiTesting: Bool
    /// `-onboarding`: forces the onboarding flow even under `-uiTesting`.
    let forceOnboarding: Bool
    /// `-skipOnboarding`: marks onboarding complete without forcing it off (same effect as `-uiTesting` alone).
    let skipOnboarding: Bool
    /// DEBUG/UI-test only (`-uiTesting -uiTestingPhotos`): exercises show locally drawn stand-in photos instead of the
    /// body-part illustration, so the photo UI can be tested without the network. Plain `-uiTesting` shows none.
    let uiTestingPhotos: Bool
    /// DEBUG/UI-test only (`-uiTesting -uiTesting3D`): the barbell bench press has a 3D version with two mistakes and a
    /// flat stand-in player. Plain `-uiTesting` has no 3D.
    let uiTesting3D: Bool
    /// DEBUG/UI-test only (`-uiTesting -uiTesting3DFails`): the same, but the player reports an error.
    let uiTesting3DFails: Bool
    /// DEBUG/UI-test only (`-uiTesting -uiTesting3DLive`): the real 3D files and player, over the network.
    let uiTesting3DLive: Bool
    #if DEBUG
    /// `-importFixture`: the onboarding/Settings CSV import step uses the bundled sample CSV
    /// (`ImportFixture.csv`) instead of presenting `.fileImporter`, since XCUITest can't drive the Files UI
    /// reliably. DEBUG-only; never available in a Release build.
    let importFixture: Bool
    /// `-importFixture <source>` (`fitbod`, `strong`, `hevy`, `fitNotes`): which sample export to use; Fitbod when
    /// no (or an unknown) value follows.
    let importFixtureSource: ImportSource
    #endif
    /// DEBUG/UI-test only (`-seedGym`): a private "Home" gym with kettlebells (20 and 24 kg) and a flat bench, set as the
    /// current gym, no photos (`DebugGymSeed`).
    let seedGym: Bool
    /// DEBUG/UI-test only (`-gymPhotoFixture`): the gym photo screen's Library button uses a generated image instead of
    /// presenting the photo picker, which XCUITest can't drive.
    let gymPhotoFixture: Bool
    /// DEBUG/UI-test only (`-fakeLocation <lat>,<lng>`): where the phone is, with location permission treated as granted.
    let fakeLocation: (latitude: Double, longitude: Double)?
    /// DEBUG/UI-test only (`-fakeGymPlaces`): Maps search returns "Iron Works Gym" and "Test Fitness" (ids
    /// `fake-iron-works`, `fake-test-fitness`), 50 m and 2 km from the fake location.
    let fakeGymPlaces: Bool
    /// DEBUG/UI-test only (`-fakeGymCatalog`): the shared gym catalogue is an in-memory fake with fixed listings for
    /// "Iron Works Gym", and that gym is seeded as the current gym (`DebugSharedGymSeed`).
    let fakeGymCatalog: Bool
    /// DEBUG/UI-test only (`-fakeSignedIn`): the sharing screens treat the phone as signed in, so a report or a
    /// confirmation is queued and sent to the fake catalogue. Nothing else about the session changes.
    let fakeSignedIn: Bool
    /// DEBUG/UI-test only (`-fakeGymAdmin`): the fake catalogue says the user moderates, and holds two flagged listings.
    let fakeGymAdmin: Bool
    /// DEBUG/UI-test only (`-fakeGymCatalogGrows`): from its second read of a gym on, the fake catalogue also lists a
    /// row machine, so a test can tell that a refresh has run and applied.
    let fakeGymCatalogGrows: Bool
    /// DEBUG/UI-test only (`-fakeAgents`): Settings › AI agents lists Muse and Claude from memory (`DebugAgents`), and
    /// Disconnect removes one; nothing is sent.
    let fakeAgents: Bool
    /// DEBUG/UI-test only (`-seedAgentWorkout`): a past workout Muse added, stored as a pull stores it (`DebugAgents`).
    let seedAgentWorkout: Bool
    /// DEBUG/UI-test only (`-fakeHealth`): Apple Health is an in-memory `FakeHealthStore` seeded with three Withings
    /// weigh-ins, plan 39's walk, strength recording and seven days of activity, and (plan 40, `DebugMeasuredSeed`) the
    /// GymRollins watch app's copy of `-seedHistory`'s Sat 19 Sep workout, so the Health flows can be tested on the
    /// simulator without HealthKit.
    let fakeHealth: Bool
    /// DEBUG/UI-test only (`-healthBeforeActivity`): Health starts on, as a build from before plan 39 left it, so Today
    /// offers the one-time "Bring in your Apple Watch activity" card.
    let healthBeforeActivity: Bool
    /// DEBUG/UI-test only (`-fakeHealthNoWatchCopy`): `-fakeHealth` without the watch app's copy, so `-seedHistory`'s
    /// Sat 19 Sep workout shows plan 39's attached Apple Watch recording instead (plan 40).
    let fakeHealthNoWatchCopy: Bool
    /// DEBUG/UI-test only (`-fakeHealthEffortUnasked`): `-fakeHealth` whose first Health request leaves the effort types
    /// unasked, as on a phone where build 4 turned Health on before they existed, so the workout detail offers the
    /// Allow pill; its ask grants them (plan 40).
    let fakeHealthEffortUnasked: Bool
    /// DEBUG/UI-test only (`-workoutStartedMinutesAgo N`): new workouts start N minutes before "now", so a workout
    /// finished under `-fixedNow` has a duration (and a calorie estimate).
    let workoutStartedMinutesAgo: Double?

    init(arguments: [String] = ProcessInfo.processInfo.arguments,
         environment: [String: String] = ProcessInfo.processInfo.environment) {
        inMemory = arguments.contains("-uiTesting")
        uiTesting = arguments.contains("-uiTesting")
        forceOnboarding = arguments.contains("-onboarding")
        skipOnboarding = arguments.contains("-skipOnboarding")
        #if DEBUG
        importFixture = arguments.contains("-importFixture")
        importFixtureSource = arguments.firstIndex(of: "-importFixture")
            .flatMap { arguments.indices.contains($0 + 1) ? ImportSource(rawValue: arguments[$0 + 1]) : nil } ?? .fitbod
        uiTestingPhotos = arguments.contains("-uiTestingPhotos")
        uiTesting3D = arguments.contains("-uiTesting3D")
        uiTesting3DFails = arguments.contains("-uiTesting3DFails")
        uiTesting3DLive = arguments.contains("-uiTesting3DLive")
        #else
        uiTestingPhotos = false
        uiTesting3D = false
        uiTesting3DFails = false
        uiTesting3DLive = false
        #endif
        #if DEBUG
        // `-noSeed` simulates a fresh install of a real user (sync UI tests pull everything from the server).
        // `-emptyStore` is the same "skip every seed" behavior, named for Task 5's first-run empty-state tests.
        seedSample = (arguments.contains("-uiTesting") || arguments.contains("-seedSample"))
            && !arguments.contains("-noSeed") && !arguments.contains("-emptyStore")
        syncBackend = Self.backend(arguments)
        simulateOffline = environment["GYM_SIMULATE_OFFLINE"] == "1"
        #else
        seedSample = false
        syncBackend = .configured
        simulateOffline = false
        #endif
        self.environment = environment
        fixedNow = arguments.firstIndex(of: "-fixedNow")
            .flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
            .flatMap { ISO8601DateFormatter().date(from: $0) }
        diskStoreURL = arguments.contains("-diskStore")
            ? FileManager.default.temporaryDirectory.appendingPathComponent("gymrollins-uitest.store") : nil
        resetStore = arguments.contains("-resetStore")
        #if DEBUG
        forgetSession = arguments.contains("-forgetSession")
        fakeHealth = arguments.contains("-fakeHealth")
        healthBeforeActivity = arguments.contains("-healthBeforeActivity")
        fakeHealthNoWatchCopy = arguments.contains("-fakeHealthNoWatchCopy")
        fakeHealthEffortUnasked = arguments.contains("-fakeHealthEffortUnasked")
        workoutStartedMinutesAgo = arguments.firstIndex(of: "-workoutStartedMinutesAgo")
            .flatMap { arguments.indices.contains($0 + 1) ? Double(arguments[$0 + 1]) : nil }
            .map { min(max($0, 0), 600) }
        seedProposal = arguments.contains("-seedProposal")
        seedTodayProposal = arguments.contains("-seedTodayProposal")
        seedKgPlanWeight = arguments.contains("-seedKgPlanWeight")
        seedInsights = arguments.contains("-seedInsights")
        seedStrength = arguments.contains("-seedStrength")
        seedLimitsDue = arguments.contains("-seedLimitsDue")
        seedGym = arguments.contains("-seedGym")
        gymPhotoFixture = arguments.contains("-gymPhotoFixture")
        fakeLocation = Self.coordinate(after: "-fakeLocation", in: arguments)
        fakeGymPlaces = arguments.contains("-fakeGymPlaces")
        fakeGymCatalog = arguments.contains("-fakeGymCatalog")
        fakeSignedIn = arguments.contains("-fakeSignedIn")
        fakeGymAdmin = arguments.contains("-fakeGymAdmin")
        fakeGymCatalogGrows = arguments.contains("-fakeGymCatalogGrows")
        fakeAgents = arguments.contains("-fakeAgents")
        seedAgentWorkout = arguments.contains("-seedAgentWorkout")
        seedHistory = arguments.contains("-seedHistory")
        seedBodyweight = arguments.contains("-seedBodyweight")
        seedPlank = arguments.contains("-seedPlank")
        seedLargeHistory = arguments.contains("-seedLargeHistory")
        largeHistoryCount = arguments.firstIndex(of: "-largeHistoryCount")
            .flatMap { arguments.indices.contains($0 + 1) ? Int(arguments[$0 + 1]) : nil }
            .map { min(max($0, 1), 1_000) } ?? 60
        #else
        forgetSession = false
        fakeHealth = false
        healthBeforeActivity = false
        fakeHealthNoWatchCopy = false
        fakeHealthEffortUnasked = false
        workoutStartedMinutesAgo = nil
        seedProposal = false
        seedTodayProposal = false
        seedKgPlanWeight = false
        seedInsights = false
        seedStrength = false
        seedLimitsDue = false
        seedGym = false
        gymPhotoFixture = false
        fakeLocation = nil
        fakeGymPlaces = false
        fakeGymCatalog = false
        fakeSignedIn = false
        fakeGymAdmin = false
        fakeGymCatalogGrows = false
        fakeAgents = false
        seedAgentWorkout = false
        seedHistory = false
        seedBodyweight = false
        seedPlank = false
        seedLargeHistory = false
        largeHistoryCount = 60
        #endif
    }

    #if DEBUG
    /// "<lat>,<lng>" after `flag`; nil when missing or out of range.
    private static func coordinate(after flag: String, in arguments: [String]) -> (latitude: Double, longitude: Double)? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        let parts = arguments[index + 1].split(separator: ",").compactMap { Double($0) }
        guard parts.count == 2, abs(parts[0]) <= 90, abs(parts[1]) <= 180 else { return nil }
        return (parts[0], parts[1])
    }

    private static func backend(_ arguments: [String]) -> SyncBackend {
        if arguments.contains("-seedConflict") { return .seededConflict }
        guard arguments.contains("-uiTesting") else { return .configured }
        let local = arguments.firstIndex(of: "-uiTestingBackend")
            .flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil } == "local"
        return local ? .uiTestLocal : .disabled
    }
    #endif
}
