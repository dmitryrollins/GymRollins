import Foundation
import GymCore
import GymData
import GymHealth
import GymSync
import Observation
import SwiftData
import os

/// App-wide dependencies. Created once at launch; injected with `.environment(env)`.
@MainActor
@Observable
final class AppEnvironment {
    let container: ModelContainer
    let now: () -> Date
    let profiles: ProfileRepository
    let routines: RoutineRepository
    let workouts: WorkoutRepository
    let body: BodyRepository
    /// Outside workouts and days of activity read from Apple Health (plan 39).
    let activities: ActivityRepository
    /// What Apple Health measured for each workout, saved and synced (plan 40).
    let measurements: MeasurementRepository
    let customExercises: CustomExerciseRepository
    let proposals: ProposalRepository
    let exercisePrefs: ExercisePreferenceRepository
    /// Gyms, their equipment items and listings (all on this iPhone until plan 21).
    let gyms: GymRepository
    /// The bundled equipment kinds and exercise requirements; unusable (no adaptation) when it failed to load.
    let gymCatalog: GymEquipmentCatalog
    /// Cleaned gym photos in Application Support (tests give it a folder of their own).
    let gymPhotos: GymPhotoStore
    /// Where the phone is, and Apple Maps' fitness centers (both fake or empty under `-uiTesting`).
    let gymLocator: any GymLocator
    let gymPlaces: any GymPlaceSearch
    /// The shared catalogue: server, cache of other people's listings, share queue (tests replace it).
    @ObservationIgnored var gymSharing: GymSharing
    /// Whether the signed-in user moderates the shared catalogue, for Settings' Moderation row.
    let gymAdmin = GymAdminStatus()
    /// The owner's "recommend more / less / never" choices (normal ones left out); change them with `setPreference`.
    var exercisePreferences: [String: ExercisePreference] = [:]
    /// Exercise photos (own media -> free-exercise-db -> wger -> illustration) and their on-demand loader.
    let media: ExerciseMediaService
    /// 3D exercises: their files and player.
    let exercise3D: Exercise3DService
    /// Downloads the coming week's 3D exercises; one for the launch, so a new run can replace the one in progress.
    @ObservationIgnored private(set) lazy var exercise3DFetchAhead = makeExercise3DFetchAhead()
    /// Exercise names in other languages (wger) with their credits; search and import matching use them too.
    let otherNames: ExerciseNamesI18n?
    /// `<API_URL>/mcp`, nil when this build has no API.
    let connectorURL: String?
    /// DEBUG's in-memory agents under `-fakeAgents` (`DebugAgents`), one list for the launch; nil otherwise.
    let fakeAgentCalls: AgentCalls?
    private let bundledLibrary: ExerciseLibrary
    private(set) var library: ExerciseLibrary
    private(set) var profile: Profile
    /// Bumps whenever routines/schedule change so screens reload.
    private(set) var planRevision = 0
    /// Bumps whenever today's plan is changed for today only (switch, add/delete exercises, set edits — anything saved
    /// to or cleared from `TodayPlanStore`), so the Apple Watch is re-sent today's title and Start.
    private(set) var todayPlanRevision = 0
    /// Bumps whenever a later day is changed for that date only (by the owner or an agent), so its 3D exercises are
    /// fetched ahead too.
    private(set) var laterDayRevision = 0
    /// Bumps whenever workouts or weigh-ins are written so Log/Body screens reload.
    private(set) var dataRevision = 0
    /// The insights and resolved outside workouts until their data may have changed (`AppEnvironment+Insights`). Not
    /// observed: filling it from a view's refresh never invalidates a view.
    @ObservationIgnored var insightsMemo = InsightsMemo()
    /// This session's Health reads per workout and the attached recordings last seen (`AppEnvironment+Measured`). Not
    /// observed: a read from a view's task never invalidates a view.
    @ObservationIgnored var measuredMemo = MeasuredMemo()
    /// Bumps when a hook, a rating or the effort ask changed a workout's measured numbers, so an open detail redraws.
    private(set) var measuredRevision = 0
    /// Bumps whenever the current gym or its equipment changes, for screens that show them.
    private(set) var gymRevision = 0
    /// Why the server refused a report or a block the user made, until the gym screen has shown it.
    var gymReportNotice: String?
    private(set) var session: WorkoutSession?
    /// The proposal just applied from the review, for Today's "Undo" toast (cleared by undo or closing it).
    private(set) var lastApplied: (id: UUID, count: Int)?
    /// Whether onboarding (Welcome -> Today) has finished; `RootView` shows `OnboardingFlow` while false.
    private(set) var onboardingComplete: Bool
    /// Auth + sync lifecycle (sign-in state, status, triggers).
    let sync: SyncCoordinator
    let syncStore: SyncStore
    /// Calorie estimates (2024 Compendium) for Summary, Log and Apple Health.
    let calories: CalorieService
    /// Apple Health sync (opt-in; plan 15).
    let health: HealthSync
    let options: LaunchOptions
    /// Local (unsynced) preferences: warm-ups, rest, progression default.
    let defaults: UserDefaults
    /// Each exercise's own working rest, on this iPhone only (`AppEnvironment+ExerciseRest`).
    let exerciseRests: ExerciseRestStore

    static let log = Logger(subsystem: "com.rollins.gymrollins", category: "app")
    private static let onboardingCompleteKey = "onboardingComplete"

    /// `makeSync` replaces the launch's sync backend (tests inject a coordinator over a fake transport); `healthStore`
    /// replaces the launch's Health store (tests hold a `FakeHealthStore`); `equipmentCatalog` the bundled equipment catalogue;
    /// `exercise3D` the 3D files and player.
    init(options: LaunchOptions = LaunchOptions(), defaults: UserDefaults = .standard,
         media: ExerciseMediaService? = nil, gymPhotos: GymPhotoStore? = nil,
         gymLocator: (any GymLocator)? = nil, gymPlaces: (any GymPlaceSearch)? = nil,
         equipmentCatalog: GymEquipmentCatalog? = nil, healthStore: (any HealthStore)? = nil,
         exercise3D: Exercise3DService? = nil,
         makeSync: (@MainActor (SyncStore, @escaping () -> Date) -> SyncCoordinator)? = nil) throws {
        if options.resetStore, let storeURL = options.diskStoreURL {
            Self.removeStoreFiles(at: storeURL)
        }
        let container = try GymStore.container(inMemory: options.inMemory && options.diskStoreURL == nil,
                                               url: options.diskStoreURL)
        let fixed = options.fixedNow
        let now: () -> Date = { fixed ?? Date() }
        let context = container.mainContext
        let syncStore = SyncStore(context: context, defaults: defaults, now: now)
        if options.resetStore { try syncStore.resetAll() } // a fresh store must not reuse old pull cursors
        // Today's switched/edited plan (UserDefaults) was made from the previous store's data: an in-memory or reset
        // store starts without it (UI tests share one day via -fixedNow, so a leftover plan leaked between tests).
        if Self.startsWithFreshStore(options) {
            Self.clearTodaySwitches(in: defaults)
            defaults.removeObject(forKey: Self.gymLocationCheckedKey)
            defaults.removeObject(forKey: ExerciseRestStore.key) // UI tests share the simulator's defaults
            defaults.removeObject(forKey: ExerciseMediaCardModel.lastSideKey) // likewise
            defaults.removeObject(forKey: PlanWeightsLbCleanup.flagKey) // a fresh store's plan hasn't been cleaned
            defaults.removeObject(forKey: Self.measuredBackfillKey) // nor have a fresh store's workouts been read (plan 40)
            defaults.removeObject(forKey: Self.gymLearningCatchUpKey) // nor have a fresh store's workouts taught a gym
        }
        if options.seedSample {
            try SampleSeed.apply(to: context, now: now())
            if options.seedHistory { try SampleSeed.applyHistory(to: context, now: now()) }
            if options.seedBodyweight { try SampleSeed.applyBodyweight(to: context, now: now()) }
            if options.seedPlank { try SampleSeed.applyPlank(to: context, now: now()) }
            if options.seedLimitsDue { try SampleSeed.applyLimitsDue(to: context, now: now()) }
            if options.seedLargeHistory {
                try SampleSeed.applyLargeHistory(to: context, now: now(), count: options.largeHistoryCount)
            }
        }
        #if DEBUG
        if options.seedProposal { try DebugProposalSeed.apply(context: context, now: now()) }
        if options.seedTodayProposal { try DebugProposalSeed.applyToday(context: context, now: now()) }
        if options.seedKgPlanWeight { try DebugPlanWeightSeed.apply(context: context, now: now()) }
        if options.seedAgentWorkout { try DebugAgents.seedWorkout(into: syncStore, now: now()) }
        if options.seedInsights { try DebugInsightsSeed.apply(context: context, now: now()) }
        if options.seedStrength { try DebugStrengthSeed.apply(context: context, now: now()) }
        if options.seedGym {
            let gym = try DebugGymSeed.apply(context: context, now: now())
            defaults.set(gym.id.uuidString, forKey: Self.currentGymKey)
        }
        if options.fakeGymCatalog {
            defaults.set(try DebugSharedGymSeed.apply(context: context, now: now()).id.uuidString, forKey: Self.currentGymKey)
        }
        #endif
        guard let url = Bundle.main.url(forResource: "exercises", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        self.container = container
        self.now = now
        self.options = options
        self.defaults = defaults
        self.exerciseRests = ExerciseRestStore(defaults: defaults)
        self.profiles = ProfileRepository(context: context, now: now)
        self.routines = RoutineRepository(context: context, now: now)
        self.workouts = WorkoutRepository(context: context, now: now)
        self.body = BodyRepository(context: context, now: now)
        self.activities = ActivityRepository(context: context, now: now)
        self.measurements = MeasurementRepository(context: context)
        self.customExercises = CustomExerciseRepository(context: context, now: now)
        self.proposals = ProposalRepository(context: context, now: now)
        self.exercisePrefs = ExercisePreferenceRepository(context: context, now: now)
        self.gyms = GymRepository(context: context, now: now)
        self.gymCatalog = equipmentCatalog ?? Self.loadGymCatalog()
        self.gymPhotos = gymPhotos ?? Self.makeGymPhotos(options: options)
        self.gymLocator = gymLocator ?? Self.makeGymLocator(options: options)
        self.gymPlaces = gymPlaces ?? Self.makeGymPlaces(options: options)
        self.connectorURL = SyncCoordinator.connectorURL(options: options)
        #if DEBUG
        self.fakeAgentCalls = options.fakeAgents ? DebugAgents(now: now()).calls : nil
        #else
        self.fakeAgentCalls = nil
        #endif
        self.media = media ?? ExerciseMediaService.make(options: options)
        self.exercise3D = exercise3D ?? Exercise3DService.make(options: options)
        let otherNames = ExerciseNamesI18n.bundled()
        self.otherNames = otherNames
        self.bundledLibrary = try ExerciseLibrary.load(from: url, otherNames: otherNames?.searchNames ?? [:],
                                                       importNames: otherNames?.importNames ?? [:])
        self.library = bundledLibrary.merging(custom: try customExercises.all())
        self.profile = try profiles.load()
        self.exercisePreferences = try exercisePrefs.all()
        let hasExistingData = ((try? self.routines.all().isEmpty) == false)
        self.onboardingComplete = Self.resolveOnboardingComplete(options: options, defaults: defaults,
                                                                  hasExistingData: hasExistingData)
        self.syncStore = syncStore
        let sync = makeSync?(syncStore, now) ?? SyncCoordinator.make(options: options, store: syncStore, now: now)
        self.sync = sync
        self.gymSharing = Self.makeGymSharing(options: options, sync: sync, gyms: gyms, catalog: gymCatalog,
                                              photoStore: self.gymPhotos, now: now)
        let calories = CalorieService(library: { [bundledLibrary] in bundledLibrary }, body: body)
        self.calories = calories
        self.health = Self.makeHealth(options: options, defaults: defaults, injected: healthStore,
                                      workouts: workouts, body: body, activities: activities, calories: calories,
                                      now: now)
        cleanUpPlanWeightsOnce()
        catchUpGymLearningOnce()
        restoreSession()
        sync.autoApply = { [weak self] in try self?.autoApplyPulledProposals() ?? 0 }
        autoApplyProposals() // proposals pulled earlier, or seeded, while auto-apply is on
        sync.onRemoteChanges = { [weak self] in
            self?.reloadAll()
            self?.cleanUpPlanWeightsOnce() // after reloadAll: the pulled profile decides the unit
            self?.syncHealthAfterPull()
        }
        sync.onLocalDataReset = { [weak self] in
            ExportService.removeExportFiles() // never share a file built from the previous account's data
            self?.health.localDataWasReset()
            self?.measuredMemo.reset() // the previous account's Health reads (plan 40)
            if let defaults = self?.defaults { Self.clearTodaySwitches(in: defaults) }
            self?.abandonSession()
            self?.reloadAll()
        }
        sync.onGymDataErased = { [weak self] in
            self?.removeGymLocalState()
            self?.exerciseRests.clear() // this phone's own, like its gyms: kept on sign-out, erased with the account
            self?.erase3DDownloads() // likewise
        }
        sync.gymPhotoFiles = self.gymPhotos
        wireHealth()
        wireGymSharing()
    }

    func setLastApplied(_ value: (id: UUID, count: Int)?) { lastApplied = value }

    /// True once any routine exists (seeded, imported or created): onboarding's "offer a template" step only
    /// applies to a genuinely empty plan.
    var hasAnyRoutine: Bool { (try? routines.all().isEmpty) == false }

    /// Finishes onboarding: optionally seeds the sample Push/Pull/Upper/Legs split (no history) when the
    /// plan is empty, then marks onboarding complete so `RootView` shows the main tabs.
    func completeOnboarding(useTemplate: Bool) {
        if useTemplate {
            do {
                try SampleSeed.applyTemplate(to: container.mainContext, now: now())
                planChanged()
            } catch {
                Self.log.error("Apply template failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        onboardingComplete = true
        defaults.set(true, forKey: Self.onboardingCompleteKey)
    }

    /// `-onboarding` always forces the flow (even under `-uiTesting`); `-uiTesting`/`-skipOnboarding` always
    /// skip it (so the flags never depend on whatever a previous run persisted); a real launch with neither
    /// flag falls back to the persisted value, defaulting to "complete" when the plan already has data (an
    /// existing install migrating onto this build) and to "not complete" on a genuinely first launch.
    private static func resolveOnboardingComplete(options: LaunchOptions, defaults: UserDefaults,
                                                  hasExistingData: Bool) -> Bool {
        if options.forceOnboarding { return false }
        if options.uiTesting || options.skipOnboarding {
            defaults.set(true, forKey: onboardingCompleteKey)
            return true
        }
        if defaults.object(forKey: onboardingCompleteKey) != nil {
            return defaults.bool(forKey: onboardingCompleteKey)
        }
        if hasExistingData {
            defaults.set(true, forKey: onboardingCompleteKey)
            return true
        }
        return false
    }

    /// Settings' "Erase all data on this iPhone" (signed-out only): wipes the local store and returns to
    /// onboarding, as if this were a fresh install. A signed-in deletion goes through
    /// `SyncCoordinator.deleteAccount()` instead, which also deletes the account's data on the server.
    func eraseAllLocalData() throws {
        ExportService.removeExportFiles()
        abandonSession(); gymSharing.invalidate() // before the wipe: requests still out must not write back
        try syncStore.resetAll()
        health.reset()
        measuredMemo.reset()
        defaults.removeObject(forKey: Self.measuredBackfillKey)
        todayPlanStore.clear()
        PlannedSwitchStore(defaults: defaults).clear()
        LaterDayPlanStore(defaults: defaults).clear()
        removeGymLocalState()
        exerciseRests.clear()
        erase3DDownloads()
        onboardingComplete = false
        defaults.set(false, forKey: Self.onboardingCompleteKey)
        reloadAll()
    }

    /// A catalog that fails to load is logged and leaves the app without gym adaptation, not without a launch.
    private static func loadGymCatalog() -> GymEquipmentCatalog {
        do { return try GymEquipmentCatalog.load() }
        catch {
            log.error("Load gym equipment catalog failed: \(error.localizedDescription, privacy: .public)")
            return .unavailable
        }
    }

    func reloadLibrary() {
        do { library = bundledLibrary.merging(custom: try customExercises.all()) }
        catch { Self.log.error("Reload library failed: \(error.localizedDescription, privacy: .public)") }
    }

    func reloadProfile() {
        do { profile = try profiles.load() }
        catch { Self.log.error("Reload profile failed: \(error.localizedDescription, privacy: .public)") }
    }

    /// A routine or the schedule changed locally: screens reload and a sync is scheduled.
    func planChanged() {
        planRevision += 1
        sync.localDataChanged()
    }

    /// A workout or weigh-in was written locally: screens reload and a sync is scheduled. A workout the watch recorded
    /// before the phone saved its finish is read now (plan 40).
    func dataChanged() {
        dataRevision += 1
        calories.invalidate()
        sync.localDataChanged()
        exportToHealth()
        readWorkoutsTheWatchRecorded()
    }

    /// The current gym or a gym's equipment changed: Today reloads, the watch is re-sent today's plan, and a synced
    /// gym's edit is pushed (a sync round does nothing for rows that aren't synced).
    func gymsChanged() {
        gymRevision += 1
        planRevision += 1
        todayPlanChanged()
        sync.localDataChanged()
    }

    /// The local copy was wiped: gyms and their photos go with it, and no gym is current any more.
    func removeGymLocalState() {
        defaults.removeObject(forKey: Self.currentGymKey)
        defaults.removeObject(forKey: Self.gymLocationCheckedKey)
        do { try gymPhotos.removeAll() }
        catch { Self.log.error("Remove gym photos failed: \(error.localizedDescription, privacy: .public)") }
    }

    /// Today's plan was saved or cleared for today (`todayPlanStore`).
    func todayPlanChanged() { todayPlanRevision += 1 }

    /// A later day's own change was saved or removed.
    func laterDaysChanged() { laterDayRevision += 1 }

    /// Screens that show workouts or weigh-ins reload (without scheduling a sync).
    func bumpDataRevision() { dataRevision += 1 }

    /// A workout's measured numbers changed outside its detail (plan 40): an open detail reads them again.
    func bumpMeasuredRevision() { measuredRevision += 1 }

    /// A custom exercise changed locally.
    func libraryChanged() {
        reloadLibrary()
        sync.localDataChanged()
    }

    /// Remote rows were applied (or the local copy was wiped): reload everything screens show, without
    /// scheduling another sync.
    private func reloadAll() {
        calories.invalidate()
        reloadProfile()
        reloadLibrary()
        reloadExercisePreferences()
        gymRevision += 1
        planRevision += 1
        dataRevision += 1
    }

    /// Restores an in-progress workout after relaunch.
    func restoreSession() {
        do {
            guard let workout = try workouts.active(), let clock = try workouts.activeClock() else { return }
            session = makeSession(workout: workout, clock: clock)
        } catch {
            Self.log.error("Restore session failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Starts a workout, or keeps the one already in progress: `saveActive` replaces the stored active
    /// workout, so starting over an existing session would silently delete its logged sets. Callers show
    /// "Resume" when `session` is set; this guard makes that the only outcome.
    func startSession(routine: Routine?, setOverrides: [UUID: [WorkoutSet]] = [:], restSec: Int? = nil,
                      loadListings: [String: UUID] = [:]) {
        guard session == nil else {
            Self.log.notice("Start session ignored: a workout is already in progress")
            return
        }
        let gymContext = gymLoadsContext(preferring: loadListings)
        let planned = routine.map {
            SessionPlanner.start(routine: $0, profile: profile, library: library, now: now(),
                                 history: { [workouts] in (try? workouts.history(exerciseId: $0, limit: 5)) ?? [] },
                                 autoWarmups: WarmupPreferences.autoWarmupsEnabled(defaults), setOverrides: setOverrides,
                                 loads: { gymContext?.loads(for: $0) }, gymId: currentGym?.id,
                                 loadListing: { gymContext?.loadListingId(for: $0) })
        } ?? SessionPlanner.empty(now: now(), gymId: currentGym?.id)
        let workout = debugStartOffset(planned)
        // Today's rest (if set) goes with this workout, so a relaunch restores it too (`makeSession`).
        ActiveRestDurationStore(defaults: defaults).save(restSec, workoutId: workout.id)
        let session = makeSession(workout: workout, clock: WorkoutClock(startedAt: workout.startedAt))
        do { try workouts.saveActive(workout, pausedAt: nil) }
        catch { Self.log.error("Start session save failed: \(error.localizedDescription, privacy: .public)") }
        self.session = session
    }

    func endSession() { session = nil }

    /// The local copy was wiped: the in-progress workout (already deleted from the store) must not come back
    /// through its session, and its rest notification must not fire.
    private func abandonSession() {
        session?.abandon()
        session = nil
    }

    private func makeSession(workout: Workout, clock: WorkoutClock) -> WorkoutSession {
        let repo = workouts
        let defaults = self.defaults
        let notifier: RestNotifier = options.inMemory
            ? NoopRestNotifier()
            : UserNotificationRestNotifier(now: now, soundEnabled: { RestPreferences.soundEnabled(defaults) })
        let restStore = ActiveRestStore(defaults: defaults)
        let workoutId = workout.id
        let session = WorkoutSession(
            workout: workout, clock: clock,
            restSeconds: TimeInterval(profile.restSec), warmupRestSeconds: TimeInterval(profile.warmupRestSec),
            notifier: notifier,
            now: now,
            persist: { w, c in try repo.saveActive(w.with(endedAt: nil, pausedSeconds: c.pausedSeconds), pausedAt: c.pausedAt) },
            previousBests: { try repo.bests(exerciseId: $0) },
            saveFinished: { try repo.save($0, records: $1) },
            discard: { try repo.discardActive() },
            // A rest that ran out while the app was gone is over: restoring it would replay the rest-over haptic.
            rest: restStore.load(workoutId: workoutId).flatMap { $0.isFinished(at: now()) ? nil : $0 },
            persistRest: { restStore.save($0, workoutId: workoutId) },
            workingRest: { [weak self] id, defaultSec in
                self.map { TimeInterval($0.workingRest(exerciseId: id, defaultSec: Int(defaultSec))) } ?? defaultSec
            },
            saveWorkingRest: { [weak self] id, seconds, defaultSec in
                self?.setWorkingRest(Int(seconds), exerciseId: id, defaultSec: Int(defaultSec))
            })
        session.restEnabled = RestPreferences.restEnabled(defaults)
        if let seconds = ActiveRestDurationStore(defaults: defaults).load(workoutId: workoutId) {
            session.restSeconds = TimeInterval(seconds)
        }
        return session
    }

    /// True when this launch's store holds none of an earlier launch's data: in-memory (UI tests without
    /// `-diskStore`) or reset (`-resetStore`). A `-diskStore` relaunch keeps its data, and so today's plan.
    static func startsWithFreshStore(_ options: LaunchOptions) -> Bool {
        (options.inMemory && options.diskStoreURL == nil) || options.resetStore
    }

    /// Deletes a SwiftData store file and its `-shm`/`-wal` siblings, ignoring not-found errors.
    private static func removeStoreFiles(at url: URL) {
        let fm = FileManager.default
        let siblings = ["-shm", "-wal"].map { URL(fileURLWithPath: url.path + $0) }
        for candidate in [url] + siblings where fm.fileExists(atPath: candidate.path) {
            do { try fm.removeItem(at: candidate) }
            catch { Self.log.error("Remove store file failed: \(error.localizedDescription, privacy: .public)") }
        }
    }
}
