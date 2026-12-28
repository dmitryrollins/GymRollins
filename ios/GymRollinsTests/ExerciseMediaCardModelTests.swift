import Foundation
import Testing
@testable import GymRollins

/// The exercise card's state: when 3D shows, which side is at the front and when the movement plays.
@MainActor
@Suite struct ExerciseMediaCardModelTests {
    fileprivate nonisolated static let folder = URL(filePath: "/3d", directoryHint: .isDirectory)

    /// 3D files that are on the phone, can be downloaded, or can't.
    private actor FakeSource: Exercise3DSource {
        nonisolated let isReady: Bool
        private let downloads: Bool
        private(set) var prepared: [String] = []
        private(set) var checked: [String] = []

        init(isReady: Bool = true, downloads: Bool = true) {
            self.isReady = isReady
            self.downloads = downloads
        }

        nonisolated func entry(for exerciseId: String) -> Exercise3DEntry? {
            guard exerciseId == "0025" else { return nil }
            return Exercise3DEntry(id: "barbell-bench-press", name: "Barbell Bench Press", frames: 108, fps: 30,
                                   muscles: [], mistakes: [.init(id: "flare", region: "elbows", label: "Elbows flare out")])
        }

        nonisolated func readyFolder(for exerciseId: String) -> URL? {
            isReady && exerciseId == "0025" ? ExerciseMediaCardModelTests.folder : nil
        }

        func prepare(_ exerciseId: String, network: Exercise3DNetwork) async throws -> URL {
            prepared.append(exerciseId)
            guard downloads else { throw URLError(.notConnectedToInternet) }
            return ExerciseMediaCardModelTests.folder
        }

        func keep(_ exerciseIds: Set<String>) async {}
        func removeDamagedFiles(of exerciseId: String) async { checked.append(exerciseId) }
        func usedBytes() async -> Int { 0 }
        func removeAll() async throws {}
    }

    /// A store of its own per test, never the simulator's shared one.
    private let defaults: UserDefaults

    init() throws {
        defaults = try #require(UserDefaults(suiteName: "ExerciseMediaCardModelTests-\(UUID().uuidString)"))
    }

    private func model(_ source: FakeSource? = FakeSource(), id: String = "0025", hasPhotos: Bool = true,
                       startsPaused: Bool = false) -> ExerciseMediaCardModel {
        ExerciseMediaCardModel(source: source, exerciseId: id, hasPhotos: hasPhotos, startsPaused: startsPaused,
                               defaults: defaults)
    }

    // MARK: Loading

    @Test func filesOnThePhoneMakeItTallFromTheStart() {
        let model = model()
        #expect(model.phase == .loading(Self.folder))
        #expect(model.isTall)
        #expect(!model.showsSwitch, "the photo is still the cover")
        model.playerReady()
        #expect(model.phase == .ready(Self.folder))
        #expect(model.isTall)
        #expect(model.showsSwitch)
    }

    @Test func itGrowsOnceTheFilesAreDownloaded() async {
        let model = model(FakeSource(isReady: false))
        #expect(model.phase == .photo)
        #expect(!model.isTall)
        await model.load()
        #expect(model.phase == .loading(Self.folder))
        #expect(model.isTall)
    }

    @Test func aFailedDownloadLeavesThePhoto() async {
        let model = model(FakeSource(isReady: false, downloads: false))
        await model.load()
        #expect(model.phase == .photo)
        #expect(!model.isTall)
        #expect(!model.showsSwitch)
    }

    /// Files already here are still reported as used, so they aren't the first to be evicted.
    @Test func openingMarksTheExerciseAsUsed() async {
        let source = FakeSource()
        let model = model(source)
        model.playerReady()
        await model.load()
        #expect(await source.prepared == ["0025"])
        #expect(model.phase == .ready(Self.folder), "loading again doesn't start over")
    }

    @Test func aFailingPlayerLeavesThePhotoForGood() async {
        let model = model()
        model.playerFailed()
        #expect(model.phase == .photo)
        #expect(!model.isTall)
        #expect(!model.showsSwitch)
        // The screen loads again when the user comes back to it: the card must not grow and shrink each time.
        await model.load()
        #expect(model.phase == .photo)
    }

    /// Damaged files would fail on every later visit too.
    @Test func aFailingPlayerHasItsFilesChecked() async {
        let source = FakeSource()
        let model = model(source)
        model.playerFailed()
        await model.fileCheck?.value
        #expect(await source.checked == ["0025"])
    }

    @Test func withoutA3DVersionNothingChanges() async {
        for model in [model(nil), model(id: "0001")] {
            await model.load()
            #expect(model.phase == .photo)
            #expect(!model.isTall)
            #expect(!model.showsSwitch)
        }
    }

    // MARK: Sides and forms

    @Test func withoutPhotosThereIsOnlyThe3DSide() {
        defaults.set(ExerciseMediaCardModel.Side.photos.rawValue, forKey: ExerciseMediaCardModel.lastSideKey)
        let model = model(hasPhotos: false)
        model.playerReady()
        #expect(model.side == .three)
        #expect(!model.showsSwitch)
        model.show(.photos)
        #expect(model.side == .three)
    }

    @Test func theLastSideIsRemembered() {
        let first = model()
        #expect(first.side == .three)
        first.show(.photos)
        #expect(first.side == .photos)
        let second = model()
        #expect(second.side == .photos)
        second.show(.three)
        #expect(model().side == .three)
    }

    @Test func choosingAFormReturnsTo3D() {
        let model = model()
        model.playerReady()
        #expect(model.mistakeId == nil)
        model.show(.photos)
        model.choose(mistakeId: "flare")
        #expect(model.mistakeId == "flare")
        #expect(model.side == .three)
        model.show(.photos)
        model.choose(mistakeId: nil)
        #expect(model.mistakeId == nil)
        #expect(model.side == .three)
    }

    /// The photo list can arrive while the screen is open.
    @Test func photosThatArriveLaterGetTheSwitch() {
        let model = model(hasPhotos: false)
        model.playerReady()
        model.photosChanged(hasPhotos: true)
        #expect(model.showsSwitch)
        #expect(model.side == .three, "nothing slides away under the user")
        model.show(.photos)
        #expect(model.side == .photos)
    }

    @Test func photosThatGoAwayLeaveThe3DSide() {
        let model = model()
        model.playerReady()
        model.show(.photos)
        model.photosChanged(hasPhotos: false)
        #expect(!model.showsSwitch)
        #expect(model.side == .three)
        #expect(self.model().side == .photos, "the side the user chose is still remembered")
    }

    // MARK: Playing

    @Test func itPlaysOnlyWhenSeen() {
        let model = model()
        #expect(!model.isPlaying(active: true), "not ready yet")
        model.playerReady()
        #expect(model.isPlaying(active: true))
        #expect(!model.isPlaying(active: false))
        model.show(.photos)
        #expect(!model.isPlaying(active: true))
        model.show(.three)
        #expect(model.isPlaying(active: true))
        model.userPlaying = false
        #expect(!model.isPlaying(active: true))
    }

    @Test func itPausesUnderTheBadgesNote() {
        let model = model()
        model.playerReady()
        model.isNoticeOpen = true
        #expect(!model.isPlaying(active: true))
        #expect(model.userPlaying, "the button keeps the user's choice")
        model.isNoticeOpen = false
        #expect(model.isPlaying(active: true))
    }

    @Test func itCanStartPaused() {
        let model = model(startsPaused: true)
        model.playerReady()
        #expect(!model.isPlaying(active: true))
        model.userPlaying = true
        #expect(model.isPlaying(active: true))
    }

    /// Choosing a mistake is asking to see it move; going back to the right form leaves the pause as it was.
    @Test func choosingAMistakePlaysIt() {
        let model = model(startsPaused: true)
        model.playerReady()
        model.choose(mistakeId: nil)
        #expect(!model.isPlaying(active: true))
        model.choose(mistakeId: "flare")
        #expect(model.isPlaying(active: true))
    }

    // MARK: Swipes

    @Test(arguments: [
        (-71, .three, .photos), (-69, .three, .three), (200, .three, .three),
        (71, .photos, .three), (69, .photos, .photos), (-200, .photos, .photos),
    ] as [(CGFloat, ExerciseMediaCardModel.Side, ExerciseMediaCardModel.Side)])
    func aSwipeCountsFromAFifthOfTheWidth(dx: CGFloat, from: ExerciseMediaCardModel.Side,
                                          to: ExerciseMediaCardModel.Side) {
        #expect(ExerciseMediaCardModel.side(afterDrag: dx, width: 350, from: from) == to)
    }
}
