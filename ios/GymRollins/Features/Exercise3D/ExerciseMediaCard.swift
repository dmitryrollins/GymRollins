import GymCore
import SwiftUI

/// The top of the exercise screen: the photos, and a moving 3D body beside them when the exercise has one.
///
/// 3D and photos are two pages next to each other. Until the player has drawn its first frame the photo lies at the
/// front as a cover; then 3D fades in over it. One photo view does both, so the photo never loads twice.
struct ExerciseMediaCard: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let exercise: Exercise
    private let player: Exercise3DService.Player
    private let media: ExerciseMediaService
    @State private var model: ExerciseMediaCardModel
    /// The photo is still under the 3D page instead of beside it. Lasts until 3D has faded in completely.
    @State private var photoIsCover = true
    /// How far the finger has moved the pages.
    @State private var drag: CGFloat = 0
    @State private var isOnScreen = false

    private static let slide = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.32)
    private static let fadeIn = Animation.easeInOut(duration: 0.45)

    init(exercise: Exercise, env: AppEnvironment) {
        self.exercise = exercise
        player = env.exercise3D.player
        // Read here and not from the view's environment, which isn't there yet: the card has to open in its final size.
        let startsPaused = UIAccessibility.isReduceMotionEnabled || ProcessInfo.processInfo.isLowPowerModeEnabled
        media = env.media
        _model = State(initialValue: ExerciseMediaCardModel(
            source: env.exercise3D.source, exerciseId: exercise.id, hasPhotos: Self.hasPhotos(exercise, in: env.media),
            startsPaused: startsPaused, defaults: env.defaults))
    }

    private static func hasPhotos(_ exercise: Exercise, in media: ExerciseMediaService) -> Bool {
        media.provider.candidates(for: exercise).contains { !$0.photos.isEmpty }
    }

    var body: some View {
        VStack(spacing: 12) {
            // 3:2 like the upstream photos, so the card doesn't jump when a photo replaces the icon.
            Color.clear
                .aspectRatio(model.isTall ? 10 / 9 : 3 / 2, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay { GeometryReader { pages(width: $0.size.width) } }
                .overlay(alignment: .top) {
                    if model.showsSwitch { sideSwitch.padding(.top, 6) }
                }
                .background(Theme.card)
                .clipShape(.rect(cornerRadius: Theme.cardRadius))
                // The 3D scene fades to black at its edges, like the page, so the card needs an outline.
                .overlay { if model.isTall { Self.hairline(.rect(cornerRadius: Theme.cardRadius)) } }
            if model.isTall, let mistakes = model.entry?.mistakes, !mistakes.isEmpty {
                // Takes its place before 3D is ready, so the page below moves only once.
                Exercise3DFormRow(mistakes: mistakes, selected: model.mistakeId) { id in
                    slidePages { model.choose(mistakeId: id) }
                }
                .opacity(model.isReady ? 1 : 0)
                .allowsHitTesting(model.isReady)
                .accessibilityHidden(!model.isReady)
            }
        }
        .onAppear { isOnScreen = true }
        .onDisappear { isOnScreen = false }
        .task { await model.load() }
        // Also at the start: the answers may have changed since `init`.
        .onChange(of: media.revision.value, initial: true) {
            let hasPhotos = Self.hasPhotos(exercise, in: media)
            // Most changes are about other exercises, and must not move the pages under a finger.
            guard hasPhotos != model.hasPhotos else { return }
            slidePages { model.photosChanged(hasPhotos: hasPhotos) }
        }
    }

    // MARK: Pages

    private var showsThree: Bool { model.isReady && model.side == .three }

    @ViewBuilder
    private func pages(width: CGFloat) -> some View {
        ZStack {
            ExercisePhotoView(exercise: exercise, iconSize: 120, showsCredit: true, fitsWholePhoto: model.isTall)
                .contentShape(.rect)
                .gesture(sidewaysPan(width: width, isEnabled: model.showsSwitch && model.side == .photos))
                // Beside the card it lies over the page's margin, and would take the taps there.
                .allowsHitTesting(!showsThree)
                // Not `accessibilityHidden(showsThree)`: its `false` would win over the body-part icon, which hides
                // itself from VoiceOver, and have the symbol's name read out.
                .accessibilityHidden(true, isEnabled: showsThree)
                .offset(x: photoOffset(width: width))
            if let entry = model.entry, let folder = model.folder {
                threePage(entry, folder: folder)
                    .opacity(model.isReady ? 1 : 0)
                    .allowsHitTesting(showsThree)
                    .accessibilityHidden(!showsThree)
                    .offset(x: (model.side == .three ? 0 : -width) + drag)
            }
            if model.showsSwitch, model.side == .three {
                edgeStrip(width: width)
            }
        }
    }

    private func photoOffset(width: CGFloat) -> CGFloat {
        guard model.side == .three else { return drag }
        return photoIsCover ? 0 : width + drag
    }

    private func threePage(_ entry: Exercise3DEntry, folder: URL) -> some View {
        ZStack(alignment: .bottom) {
            playerView(entry, folder: folder)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(DisplayName.of(exercise.name)), \(formName(entry))")
                .accessibilityAddTraits(.isImage)
                .accessibilityIdentifier("exercise.3d")
            HStack {
                AIPhotoBadge(title: Exercise3DNotice.title, message: Exercise3DNotice.message,
                             label: "AI-generated 3D. Double-tap for details.", identifier: "exercise.3d.aiBadge",
                             onNotice: { model.isNoticeOpen = $0 })
                    .overlay { Self.hairline(.capsule) }
                Spacer()
                playPauseButton
            }
            .padding(.leading, 10)
            .padding([.trailing, .bottom], 8)
        }
    }

    private static func hairline(_ shape: some InsettableShape) -> some View {
        shape.strokeBorder(Theme.divider, lineWidth: 1).allowsHitTesting(false)
    }

    private func formName(_ entry: Exercise3DEntry) -> String {
        entry.mistakes.first { $0.id == model.mistakeId }?.spokenLabel ?? "Right form"
    }

    @ViewBuilder
    private func playerView(_ entry: Exercise3DEntry, folder: URL) -> some View {
        switch player {
        case .live:
            Exercise3DPlayer(entry: entry, folder: folder,
                             playing: model.isPlaying(active: isOnScreen && scenePhase == .active),
                             mistakeId: model.mistakeId, onReady: playerReady, onError: model.playerFailed)
        case .standIn:
            Theme.cardInner.task { playerReady() }
        case .failing:
            Theme.cardInner.task { model.playerFailed() }
        }
    }

    private func playerReady() {
        withAnimation(Self.fadeIn) {
            model.playerReady()
        } completion: {
            photoIsCover = false
        }
    }

    // MARK: Changing side

    /// Where a swipe to the photos starts. The rest of the page is for turning the body. Clear of the switch above it
    /// and the play button below it.
    private func edgeStrip(width: CGFloat) -> some View {
        Color.clear
            .contentShape(.rect)
            .frame(width: 44)
            .gesture(sidewaysPan(width: width, isEnabled: true))
            .padding(.top, 56)
            .padding(.bottom, 60)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityHidden(true)
    }

    private func sidewaysPan(width: CGFloat, isEnabled: Bool) -> SidewaysPan {
        SidewaysPan(isEnabled: isEnabled) { dx in
            // Only toward the other page.
            drag = model.side == .three ? min(0, max(-width, dx)) : max(0, min(width, dx))
        } onEnd: { dx in
            slidePages {
                if let dx {
                    let side = ExerciseMediaCardModel.side(afterDrag: dx, width: width, from: model.side)
                    if side != model.side { model.show(side) }
                }
            }
        }
    }

    /// Every change of side goes through here. The finger's distance goes too: a drag cut short by the switch or a
    /// form may not report its end.
    private func slidePages(_ change: () -> Void) {
        withAnimation(reduceMotion ? nil : Self.slide) {
            change()
            drag = 0
        }
    }

    // MARK: Controls

    private var sideSwitch: some View {
        HStack(spacing: 0) {
            switchButton("3D", side: .three)
            switchButton("Photos", side: .photos)
        }
        .padding(.horizontal, 3)
        // Lower than the buttons, which are as tall as a finger needs.
        .background { Capsule().fill(Theme.cardInner).padding(.vertical, 6) }
        // Two words over a card that doesn't grow with the text.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func switchButton(_ title: String, side: ExerciseMediaCardModel.Side) -> some View {
        let isSelected = model.side == side
        return Button { slidePages { model.show(side) } } label: {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .background(isSelected ? Theme.selectedSegment : .clear, in: .capsule)
                .padding(.horizontal, 4)
                .frame(minHeight: Theme.minTapSize)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("exercise.3d.switch.\(side.rawValue)")
    }

    private var playPauseButton: some View {
        Button { model.userPlaying.toggle() } label: {
            Image(systemName: model.userPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: Theme.minTapSize, height: Theme.minTapSize)
                .background(Theme.cardInner.opacity(0.85), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.userPlaying ? "Pause" : "Play")
        .accessibilityIdentifier("exercise.3d.playPause")
    }
}

/// Wording of the "AI" badge on the 3D page.
enum Exercise3DNotice {
    static let title = "AI-generated 3D"
    static let message = "The body and the movement are made by computer, not recorded from a person. The form or " +
        "setup may differ. Follow the written instructions, and stop if anything feels wrong."
}
