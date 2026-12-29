import ExercisePlayer
import Observation
import SwiftUI
import Testing
import UIKit
@testable import GymRollins

/// RealityKit crashes the app at about 65 live players, so the exercise screen has to let each one go. This opens the
/// app's own screen with the real player and the real files, far more often than that in one launch, and holds every
/// player weakly. Needs the network: run with `TEST_RUNNER_LIVE_3D=1`.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["LIVE_3D"] == "1"))
final class Exercise3DReleaseTests {
    private static let ids = ["0025", "0043", "0313"]

    private let root = FileManager.default.temporaryDirectory.appending(path: "live-3d-release-\(UUID().uuidString)")
    private let session = URLSession(configuration: .ephemeral)
    private let suite = "Exercise3DReleaseTests.\(UUID().uuidString)"
    private var window: UIWindow?
    /// Every player seen so far. Weak, so this list keeps none alive.
    private var players: [WeakPlayer] = []

    deinit {
        session.invalidateAndCancel()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    @Test func goingBackFreesThePlayer() async throws {
        let place = Place()
        try await show(place)
        for opening in 0..<75 {
            place.path = [Self.ids[opening % Self.ids.count]]
            let player = WeakPlayer(try await playingPlayer())
            place.path = []
            try await expectFreed(player, "opening \(opening + 1)")
        }
        try finish(expected: 75)
    }

    /// Back before the first frame: the files are still being read, and the player has not started its clock.
    @Test func goingBackBeforeItIsReadyFreesThePlayer() async throws {
        let place = Place()
        try await show(place)
        for opening in 0..<10 {
            place.path = [Self.ids[opening % Self.ids.count]]
            let player = WeakPlayer(try await self.player { $0.frameCount == 0 })
            place.path = []
            try await expectFreed(player, "opening \(opening + 1)")
        }
        try finish(expected: 10)
    }

    @Test func anotherExerciseInTheSameScreenFreesThePlayer() async throws {
        let place = Place()
        place.path = [Self.ids[0]]
        place.shown = Self.ids[0]
        try await show(place)
        var last = WeakPlayer(try await playingPlayer())
        for change in 1...20 {
            place.shown = Self.ids[change % Self.ids.count]
            let old = last
            last = WeakPlayer(try await playingPlayer(after: old))
            try await expectFreed(old, "change \(change)")
        }
        place.path = []
        try await expectFreed(last, "the last one")
        try finish(expected: 21)
    }

    @Test func switchingToPhotosAndBackKeepsOnePlayerAndFreesIt() async throws {
        let automation = try #require(Automation(), "the switch can't be found without the accessibility elements")
        defer { automation.restore() }
        let place = Place()
        try await show(place)
        for opening in 0..<10 {
            place.path = [Self.ids[opening % Self.ids.count]]
            let player = WeakPlayer(try await playingPlayer())
            for _ in 0..<2 {
                try await tap("exercise.3d.switch.photos")
                try await wait("the player to pause") { player.view?.playing == false }
                try await tap("exercise.3d.switch.three")
                try await wait("the player to go on") { player.view?.playing == true }
            }
            #expect(livePlayers == 1, "the switch must not make a second player")
            // Every other time the screen closes on the photos, and the next one opens on them.
            let closesOnPhotos = opening % 2 == 1
            if closesOnPhotos { try await tap("exercise.3d.switch.photos") }
            place.path = []
            try await expectFreed(player, "opening \(opening + 1)")
            guard closesOnPhotos else { continue }
            place.path = [Self.ids[opening % Self.ids.count]]
            let hidden = WeakPlayer(try await self.player { $0.frameCount > 0 })
            try await tap("exercise.3d.switch.three")
            try await wait("the player to start") { hidden.view?.playing == true }
            place.path = []
            try await expectFreed(hidden, "opened on photos, opening \(opening + 1)")
        }
        try finish(expected: 15)
    }

    // MARK: The screen

    /// Shows the app's exercise screen above an empty list, with its files already on the phone.
    private func show(_ place: Place) async throws {
        let manifest = try #require(Exercise3DManifest.bundled())
        let store = Exercise3DStore(manifest: manifest, session: session, root: root)
        for id in Self.ids { try await store.prepare(id, network: .any) }
        let env = try AppEnvironment(options: LaunchOptions(arguments: ["-uiTesting", "-uiTestingPhotos"]),
                                     defaults: try #require(UserDefaults(suiteName: suite)),
                                     exercise3D: Exercise3DService(source: store, player: .live))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        // Outside the app's own scene SwiftUI takes the app to be in the background, and nothing would play.
        window.rootViewController = UIHostingController(
            rootView: Screens(place: place).environment(env).environment(\.scenePhase, .active))
        window.makeKeyAndVisible()
        self.window = window
    }

    private func finish(expected: Int) throws {
        #expect(players.count == expected, "players seen")
        #expect(livePlayers == 0)
        window?.rootViewController = nil
        window?.isHidden = true
        window = nil
    }

    // MARK: The players

    private var livePlayers: Int { players.count { $0.view != nil } }

    /// The player on screen once its movement runs: only then does its clock hold on to it.
    private func playingPlayer(after old: WeakPlayer? = nil) async throws -> ExercisePlayerView {
        try await player { $0 !== old?.view && $0.playing && $0.currentFrame > 0 }
    }

    private func player(where matches: (ExercisePlayerView) -> Bool) async throws -> ExercisePlayerView {
        var found: ExercisePlayerView?
        try await wait("a player") {
            let all = window?.subviews(of: ExercisePlayerView.self) ?? []
            for view in all where !players.contains(where: { $0.view === view }) { players.append(WeakPlayer(view)) }
            found = all.first(where: matches)
            return found != nil
        }
        return try #require(found)
    }

    private func expectFreed(_ player: WeakPlayer, _ what: String) async throws {
        try await wait("the player to be freed: \(what), \(livePlayers) alive") { player.view == nil }
    }

    /// Stops the test when the time is up: after one player that stays, the rest would only lead to the crash.
    private func wait(_ what: String, until done: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !done() {
            guard ContinuousClock.now < deadline else { throw TimedOut(what: what) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Presses a button of the screen the way VoiceOver does.
    private func tap(_ identifier: String) async throws {
        var pressed = false
        try await wait("the button \(identifier)") {
            pressed = window?.element(identifier)?.accessibilityActivate() ?? false
            return pressed
        }
    }
}

@MainActor
@Observable
private final class Place {
    var path: [String] = []
    /// When set, the open screen shows this exercise instead of the one it was opened for.
    var shown: String?
}

private struct Screens: View {
    @Bindable var place: Place

    var body: some View {
        NavigationStack(path: $place.path) {
            Color.clear.navigationDestination(for: String.self) { ExerciseDetailView(exerciseId: place.shown ?? $0) }
        }
    }
}

@MainActor
private final class WeakPlayer {
    private(set) weak var view: ExercisePlayerView?
    init(_ view: ExercisePlayerView) { self.view = view }
}

private struct TimedOut: Error, CustomStringConvertible {
    let what: String
    var description: String { "Waited 10 s for \(what)" }
}

/// SwiftUI makes the accessibility elements, which hold the buttons, only while VoiceOver or a UI test asks for them.
/// This turns on what a UI test turns on, and puts it back. For tests only: the system has no public call for it.
@MainActor
private struct Automation {
    private let set: @convention(c) (Int32) -> Void
    private let before: Int32

    init?() {
        guard let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
              let get = dlsym(library, "_AXSAutomationEnabled"),
              let set = dlsym(library, "_AXSSetAutomationEnabled") else { return nil }
        before = unsafeBitCast(get, to: (@convention(c) () -> Int32).self)()
        self.set = unsafeBitCast(set, to: (@convention(c) (Int32) -> Void).self)
        self.set(1)
    }

    func restore() { set(before) }
}

private extension UIView {
    func subviews<View: UIView>(of type: View.Type) -> [View] {
        subviews.flatMap { ($0 as? View).map { [$0] } ?? $0.subviews(of: type) }
    }
}

private extension NSObject {
    /// The accessibility element with this identifier, in this one or below it.
    @MainActor
    func element(_ identifier: String) -> NSObject? {
        // By name: SwiftUI's elements have an identifier without declaring `UIAccessibilityIdentification`.
        let key = #selector(getter: UIAccessibilityIdentification.accessibilityIdentifier)
        if responds(to: key), perform(key)?.takeUnretainedValue() as? String == identifier { return self }
        let children = (accessibilityElements ?? []) + ((self as? UIView)?.subviews ?? [])
        for case let child as NSObject in children {
            if let found = child.element(identifier) { return found }
        }
        return nil
    }
}
