import SwiftUI

enum AppTab: Hashable { case today, body, library, log }

struct RootView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = .today
    @State private var incoming = IncomingWorkoutCoordinator()

    var body: some View {
        Group {
            if env.onboardingComplete {
                mainTabs
                #if DEBUG
                    // During a workout the probe is on the workout flow instead (one probe on screen).
                    .overlay(alignment: .top) { if FakeWatchTransport.isEnabled && env.session == nil { FakeWatchProbe() } }
                #endif
            } else {
                OnboardingFlow().preferredColorScheme(.dark)
            }
        }
        .onOpenURL { receive($0) }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let url = activity.webpageURL { receive(url) }
        }
        .onChange(of: env.onboardingComplete) { _, _ in incoming.showIfReady(env: env, showToday: showToday) }
    }

    private func receive(_ url: URL) { incoming.receive(url, env: env, showToday: showToday) }

    private func showToday() { tab = .today }

    /// What the coming week's exercises depend on; a new value fetches their 3D versions again.
    private struct FetchAheadKey: Equatable {
        let plan, today, laterDays: Int
        let day: String
    }

    /// The day is up to date whenever the app becomes active, because `scenePhase` redraws this view.
    private var fetchAheadKey: FetchAheadKey {
        FetchAheadKey(plan: env.planRevision, today: env.todayPlanRevision, laterDays: env.laterDayRevision,
                      day: TodayPlan.dayKey(env.now()))
    }

    private var mainTabs: some View {
        TabView(selection: $tab) {
            Tab("Today", systemImage: "dumbbell", value: .today) { TodayView() }
            Tab("Body", systemImage: "figure.stand", value: .body) { BodyView() }
            Tab("Library", systemImage: "books.vertical", value: .library) { LibraryView() }
            Tab("Log", systemImage: "calendar", value: .log) { LogView() }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .task {
            await env.sync.start()
            await env.syncHealth() // after the session is restored: the Health import checks who is signed in
        }
        .task(id: fetchAheadKey) { await env.exercise3DFetchAhead?.run() }
        // Not part of the key: that would stop and restart the downloads on every weigh-in. A task of its own, so the
        // next save doesn't cancel a run this one started.
        .onChange(of: env.dataRevision) { Task { await env.exercise3DFetchAhead?.runIfWeekChanged() } }
        .onChange(of: scenePhase) { _, phase in
            env.sync.setActive(phase == .active)
            if phase == .active {
                UserNotificationRestNotifier.clearDelivered()
                Task { await env.syncHealth() }
                Task { await env.runShareOutbox() }
                Task { await env.exercise3DFetchAhead?.resume() }
            }
        }
    }
}
