import ExercisePlayer
import Foundation
import RealityKit
import SwiftUI
import Testing
import UIKit
@testable import GymRollins

/// The vendored 3D player: which touches it keeps, and that our entry is one it can read.
@MainActor
@Suite struct Exercise3DPlayerTests {
    private let entry = Exercise3DEntry(
        id: "barbell-bench-press", name: "Barbell Bench Press", frames: 108, fps: 30,
        muscles: [.init(name: "Chest", share: 1), .init(name: "Front Delts", share: 0.6),
                  .init(name: "Triceps", share: 0.6)],
        mistakes: [.init(id: "flare", region: "elbows", label: "Elbows flare out"),
                   .init(id: "half", region: "chest", label: "Only half of the way down"),
                   .init(id: "hips", region: "hips", label: "Hips come off the bench")])

    @Test func onlySidewaysDragsTurnTheBody() {
        #expect(ExercisePlayerView.startsTurn(velocity: CGPoint(x: 80, y: 20)))
        #expect(ExercisePlayerView.startsTurn(velocity: CGPoint(x: -80, y: 20)))
        #expect(!ExercisePlayerView.startsTurn(velocity: CGPoint(x: 20, y: 80)))
        #expect(!ExercisePlayerView.startsTurn(velocity: CGPoint(x: 50, y: 50)))   // a tie scrolls
    }

    @Test func turningBeatsScrollingAndSwipeBackButNotTheScreenEdge() {
        #expect(ExercisePlayerView.turnBeats(UIScrollView().panGestureRecognizer))
        #expect(ExercisePlayerView.turnBeats(UIPanGestureRecognizer()))
        #expect(!ExercisePlayerView.turnBeats(UIScreenEdgePanGestureRecognizer()))
        #expect(!ExercisePlayerView.turnBeats(UIPinchGestureRecognizer()))
    }

    /// The view is asked about the page's scrolling too, and must only judge its own drag.
    @Test func theViewHoldsBackOnlyItsOwnDrag() throws {
        let view = ExercisePlayerView(frame: .zero)
        let recognizers = try #require(view.gestureRecognizers)
        let turn = try #require(recognizers.first { $0 is UIPanGestureRecognizer })
        // At rest its speed is zero: not sideways.
        #expect(!view.gestureRecognizerShouldBegin(turn))
        for other in recognizers where other !== turn {
            #expect(view.gestureRecognizerShouldBegin(other))
        }
        #expect(view.gestureRecognizerShouldBegin(UIScrollView().panGestureRecognizer))
    }

    /// Only the drag holds the page's scrolling back: a pinch or a tap must not delay it.
    @Test func thePagesScrollingWaitsForTheDragOnly() throws {
        let view = ExercisePlayerView(frame: .zero)
        let scroll = UIScrollView().panGestureRecognizer
        let own = try #require(view.gestureRecognizers)
        #expect(own.count == 3)
        for recognizer in own {
            #expect(view.gestureRecognizer(recognizer, shouldBeRequiredToFailBy: scroll)
                == (recognizer is UIPanGestureRecognizer))
        }
    }

    /// A finger that only scrolls the page past the body must not stop its slow rotation, so the view may not act on
    /// a touch before a drag, pinch or tap has been recognized.
    @Test func theViewIgnoresTouchesUntilAGestureIsRecognized() {
        let onTouch = NSSelectorFromString("gestureRecognizer:shouldReceiveTouch:")
        #expect(!ExercisePlayerView(frame: .zero).responds(to: onTouch))
    }

    @Test func anEntryBecomesAnUpstreamExercise() throws {
        let exercise = try Exercise3DPlayer.exercise(from: entry)
        #expect(exercise.id == "barbell-bench-press")
        #expect(exercise.muscles.map(\.name) == ["Chest", "Front Delts", "Triceps"])
        #expect(exercise.muscles.map(\.share) == [1, 0.6, 0.6])
        #expect(exercise.mistakes.map(\.id) == ["flare", "half", "hips"])
        #expect(exercise.mistakes.map(\.region) == ["elbows", "chest", "hips"])
    }

    /// The real player with the real files, so it needs the network: run with `TEST_RUNNER_LIVE_3D=1`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LIVE_3D"] == "1"))
    func thePlayerDrawsADownloadedExercise() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "live-3d-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try await LiveFiles.download(entry.id, to: folder)

        let outcome = Outcome()
        let player = Exercise3DPlayer(entry: entry, folder: folder, playing: true, mistakeId: nil,
                                      onReady: { outcome.ready = true }, onError: { outcome.failed = true })
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 354)
        window.rootViewController = UIHostingController(rootView: player.ignoresSafeArea())
        window.isHidden = false
        defer { window.isHidden = true }

        let deadline = ContinuousClock.now + .seconds(20)
        while !outcome.ready, !outcome.failed, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(!outcome.failed)
        try #require(outcome.ready, "the player wasn't ready within 20 s")
        try await Task.sleep(for: .seconds(1))

        // `ARView.snapshot` reads what RealityKit drew; rendering the layers would leave the Metal view blank.
        let view = try #require(window.firstSubview(of: ARView.self))
        let image: UIImage = try #require(await withCheckedContinuation { continuation in
            view.snapshot(saveToHDR: false) { continuation.resume(returning: $0) }
        })
        Attachment.record(try #require(image.pngData()), named: "exercise3d-live.png")
        // The backdrop alone is a dark gradient: the light body and the coral muscles show the model was drawn.
        let pixels = try #require(Pixels(image))
        #expect(pixels.share { r, g, b in r > 110 && g > 110 && b > 110 } > 0.02, "no light body in the picture")
        // Coral on a shaded body is pale, and the bar hides some of the chest. Grey and white can't pass.
        #expect(pixels.share { r, g, b in r > 110 && r * 10 > g * 13 && r * 10 > b * 13 } > 0.001, "no coral muscle")
    }
}

@MainActor
private final class Outcome {
    var ready = false
    var failed = false
}

/// The files one exercise needs, from the pinned commit, in the layout the player reads.
private enum LiveFiles {
    static let base = URL(string: "https://cdn.jsdelivr.net/gh/cihataykas/talktofit-3d-exercises"
        + "@bb23e63eb1ffb52d192842584e12abadb783ffe4/data/")!

    private struct Header: Decodable {
        struct Piece: Decodable {
            let name: String
            init(from decoder: any Decoder) throws {
                var values = try decoder.unkeyedContainer()
                name = try values.decode(String.self)
            }
        }
        let rig: String
        let prop, stationary: String?
        let pieces: [Piece]?
        let rigid: [String]?
    }

    static func download(_ id: String, to folder: URL) async throws {
        let clip = try await fetch("clips/\(id)-male.bin", to: folder)
        // "TTF1", where the data starts (little-endian), then the JSON header.
        let start = clip[4..<8].reversed().reduce(0) { $0 << 8 | Int($1) }
        let header = try JSONDecoder().decode(Header.self, from: clip[8..<start])
        var equipment = Set([header.prop, header.stationary].compactMap { $0 })
        equipment.formUnion((header.pieces ?? []).map(\.name) + (header.rigid ?? []))
        for name in ["rigs/\(header.rig)"] + equipment.map({ "equipment/\($0)" }) {
            try await fetch("\(name).json", to: folder)
            try await fetch("\(name).bin", to: folder)
        }
        try await fetch("skins/male.jpg", to: folder)
    }

    @discardableResult
    private static func fetch(_ path: String, to folder: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: base.appending(path: path))
        try #require((response as? HTTPURLResponse)?.statusCode == 200, "no \(path)")
        let file = folder.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
        return data
    }
}

/// An image's pixels as RGBA bytes, for asking what share of them look some way.
private struct Pixels {
    private let bytes: [UInt8]

    init?(_ image: UIImage) {
        guard let cg = image.cgImage else { return nil }
        var bytes = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: cg.width, height: cg.height,
                                          bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            return true
        }
        guard drawn else { return nil }
        self.bytes = bytes
    }

    func share(where matches: (Int, Int, Int) -> Bool) -> Double {
        let count = stride(from: 0, to: bytes.count, by: 4).count {
            matches(Int(bytes[$0]), Int(bytes[$0 + 1]), Int(bytes[$0 + 2]))
        }
        return Double(count) / Double(bytes.count / 4)
    }
}

private extension UIView {
    func firstSubview<View: UIView>(of type: View.Type) -> View? {
        for subview in subviews {
            if let found = subview as? View ?? subview.firstSubview(of: type) { return found }
        }
        return nil
    }
}
