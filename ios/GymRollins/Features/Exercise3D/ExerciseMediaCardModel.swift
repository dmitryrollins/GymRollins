import Observation
import SwiftUI

/// What the exercise card shows: the photo alone, or 3D and photos side by side. Every way 3D can fail ends in
/// `.photo`, which is the screen without 3D.
@MainActor
@Observable
final class ExerciseMediaCardModel {
    enum Side: String { case three, photos }

    enum Phase: Equatable {
        /// No 3D version, not downloaded, or it couldn't be shown.
        case photo
        /// The files are in this folder and the player is starting behind the photo.
        case loading(URL)
        case ready(URL)
    }

    static let lastSideKey = "exercise3D.lastSide"
    /// How long the card takes to grow or shrink, moving the page below it.
    static let growthDuration = 0.3

    /// The 3D version's names and mistakes; nil when the exercise has none.
    let entry: Exercise3DEntry?
    private(set) var phase: Phase = .photo
    private(set) var side: Side = .three
    private(set) var hasPhotos: Bool
    /// Nil is the right form.
    private(set) var mistakeId: String?
    /// The play/pause button's state; `isPlaying` also asks whether the movement can be seen.
    var userPlaying: Bool
    /// The AI badge's note lies over the card. The movement waits under it and goes on when it closes.
    var isNoticeOpen = false

    @ObservationIgnored private let source: (any Exercise3DSource)?
    @ObservationIgnored private let exerciseId: String
    @ObservationIgnored private let defaults: UserDefaults
    /// The player had an error. Not tried again on this screen, or the card would grow and shrink on every return.
    @ObservationIgnored private var playerHasFailed = false
    /// The check of the files after the player failed, for tests to wait for.
    @ObservationIgnored private(set) var fileCheck: Task<Void, Never>?

    init(source: (any Exercise3DSource)?, exerciseId: String, hasPhotos: Bool, startsPaused: Bool,
         defaults: UserDefaults) {
        self.source = source
        self.exerciseId = exerciseId
        self.hasPhotos = hasPhotos
        self.defaults = defaults
        entry = source?.entry(for: exerciseId)
        userPlaying = !startsPaused
        guard entry != nil else { return }
        if hasPhotos { side = defaults.string(forKey: Self.lastSideKey).flatMap(Side.init) ?? .three }
        if let folder = source?.readyFolder(for: exerciseId) { phase = .loading(folder) }
    }

    /// 3D is here or about to be, so the card has its height and the forms their place.
    var isTall: Bool { phase != .photo }

    var isReady: Bool { if case .ready = phase { true } else { false } }

    var showsSwitch: Bool { isReady && hasPhotos }

    /// Where the player finds its files, from the moment they are on the phone.
    var folder: URL? {
        switch phase {
        case .photo: nil
        case .loading(let folder), .ready(let folder): folder
        }
    }

    /// Downloads what is missing. With the files already here it only marks the exercise as just used.
    func load() async {
        guard let source, entry != nil, !playerHasFailed else { return }
        // No signal, or a file that can't be trusted: the photo stays, and the next visit tries again.
        guard let folder = try? await source.prepare(exerciseId, network: .any) else { return }
        guard phase == .photo, !playerHasFailed else { return }
        resize { phase = .loading(folder) }
    }

    func playerReady() {
        guard case .loading(let folder) = phase else { return }
        phase = .ready(folder)
    }

    func playerFailed() {
        playerHasFailed = true
        // A damaged file of the right size looks fine until its hash is taken. The next visit downloads it again.
        if let source { fileCheck = Task { [exerciseId] in await source.removeDamagedFiles(of: exerciseId) } }
        resize { phase = .photo }
    }

    /// The media answers changed while the screen is open. Photos that arrive only add the switch, so nothing slides
    /// away under the user.
    func photosChanged(hasPhotos: Bool) {
        self.hasPhotos = hasPhotos
        if !hasPhotos { side = .three }
    }

    /// The app opens on the side used last, on every exercise.
    func show(_ side: Side) {
        guard hasPhotos else { return }
        self.side = side
        defaults.set(side.rawValue, forKey: Self.lastSideKey)
    }

    /// A mistake is chosen to see it move, so it plays even after a pause.
    func choose(mistakeId: String?) {
        self.mistakeId = mistakeId
        if mistakeId != nil { userPlaying = true }
        if side != .three { show(.three) }
    }

    /// `active` is whether the screen is in front and the app in the foreground.
    func isPlaying(active: Bool) -> Bool {
        active && isReady && side == .three && userPlaying && !isNoticeOpen
    }

    /// The side a drag ends on: it counts from a fifth of the card's width, toward the other side only.
    static func side(afterDrag dx: CGFloat, width: CGFloat, from side: Side) -> Side {
        let needed = width * 0.2
        switch side {
        case .three: return dx <= -needed ? .photos : .three
        case .photos: return dx >= needed ? .three : .photos
        }
    }

    /// In an animation of its own, so everything below the card moves along with it.
    private func resize(_ change: () -> Void) {
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .easeInOut(duration: Self.growthDuration), change)
    }
}
