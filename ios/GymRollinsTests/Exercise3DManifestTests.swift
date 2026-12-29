import Foundation
import Testing
@testable import GymRollins

/// The list of 3D files: the bundled one is readable, and one that could fetch or write elsewhere is refused.
@Suite struct Exercise3DManifestTests {
    private static let base = "https://cdn.example.com/lib/data/"
    private static let commit = String(repeating: "ab", count: 20)
    private static let skin = "skins/male.jpg"
    private static let clip = "clips/press.bin"

    private static func data(baseURL: String = base, commit: String = commit, paths: [String] = [skin, clip],
                             uses: [String] = [skin, clip], sha256: String = String(repeating: "0", count: 64),
                             size: Int = 3) throws -> Data {
        let files = Dictionary(uniqueKeysWithValues: paths.map { ($0, ["size": size, "sha256": sha256] as [String: Any]) })
        let entry: [String: Any] = ["id": "press", "name": "Press", "frames": 1, "fps": 30, "muscles": [], "mistakes": []]
        return try JSONSerialization.data(withJSONObject: [
            "commit": commit, "baseURL": baseURL, "files": files,
            "exercises": ["0001": ["entry": entry, "files": uses]]
        ])
    }

    @Test func theBundledManifestListsTheBenchPress() throws {
        let manifest = try #require(Exercise3DManifest.bundled())
        let bench = try #require(manifest.exercises["0025"])
        #expect(bench.entry.id == "barbell-bench-press")
        #expect(bench.files.first == "skins/male.jpg")
        #expect(bench.clip == "clips/barbell-bench-press-male.bin")
        #expect(manifest.url(for: bench.clip).absoluteString.hasSuffix("/data/clips/barbell-bench-press-male.bin"))
    }

    @Test func aWellFormedManifestIsRead() throws {
        let manifest = try Exercise3DManifest(data: Self.data())
        #expect(manifest.commit == Self.commit)
        #expect(manifest.exercises["0001"]?.files == [Self.skin, Self.clip])
        #expect(manifest.files[Self.clip]?.size == 3)
        #expect(manifest.url(for: Self.clip).absoluteString == Self.base + Self.clip)
    }

    @Test(arguments: ["http://cdn.example.com/lib/data/", "https://cdn.example.com/lib/data", "file:///lib/data/", ""])
    func anUnsafeBaseAddressIsRefused(_ address: String) {
        #expect(throws: Exercise3DManifest.Invalid.baseURL) {
            try Exercise3DManifest(data: Self.data(baseURL: address))
        }
    }

    @Test(arguments: ["../secret.bin", "clips/../x.bin", "clips/a/b.bin", "/clips/a.bin", "clips/a.exe", "other/a.bin",
                      "clips/.bin", "clips/a%2Fb.bin", "clips/a.bin\n"])
    func aPathOutsideTheLayoutIsRefused(_ path: String) {
        #expect(throws: Exercise3DManifest.Invalid.file(path)) {
            try Exercise3DManifest(data: Self.data(paths: [Self.skin, Self.clip, path]))
        }
    }

    @Test func aFileThatCannotBeCheckedIsRefused() {
        #expect(throws: Exercise3DManifest.Invalid.self) { try Exercise3DManifest(data: Self.data(sha256: "abc")) }
        #expect(throws: Exercise3DManifest.Invalid.self) { try Exercise3DManifest(data: Self.data(size: 0)) }
    }

    /// The commit names a folder on the phone.
    @Test(arguments: ["", "..", "main", "../../Documents"])
    func aCommitThatIsNotAHashIsRefused(_ commit: String) {
        #expect(throws: Exercise3DManifest.Invalid.commit) { try Exercise3DManifest(data: Self.data(commit: commit)) }
    }

    /// The clip is written last to mark a complete exercise, so its place in the list matters.
    @Test(arguments: [[skin, "rigs/missing.bin", clip], [clip, skin], [clip, clip], [skin], []])
    func anExerciseWithAnUnlistedFileOrNoClipAtTheEndIsRefused(_ uses: [String]) {
        #expect(throws: Exercise3DManifest.Invalid.exercise("0001")) {
            try Exercise3DManifest(data: Self.data(uses: uses))
        }
    }

    @Test func aMissingManifestMeansNo3D() {
        #expect(Exercise3DManifest.bundled(Bundle(for: BundleMarker.self)) == nil)
    }
}

private final class BundleMarker {}
