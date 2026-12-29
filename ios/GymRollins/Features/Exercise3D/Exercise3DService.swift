import Foundation

/// Where 3D exercises come from and what plays them, chosen once at launch and held by `AppEnvironment`, so the whole
/// app shares one store and its downloads.
struct Exercise3DService: Sendable {
    enum Player: Sendable {
        case live
        /// UI tests: a flat colour that is ready at once.
        case standIn
        /// UI tests: a player that only reports an error.
        case failing
    }

    /// Nil: no 3D anywhere, and every screen is as it was without it.
    let source: (any Exercise3DSource)?
    let player: Player

    /// Real launches use the store. `-uiTesting` stays without network and without 3D, unless a 3D flag is added.
    static func make(options: LaunchOptions) -> Exercise3DService {
        #if DEBUG
        if options.uiTesting, !options.uiTesting3DLive {
            if options.uiTesting3DFails { return Exercise3DService(source: Stub3DSource(), player: .failing) }
            return Exercise3DService(source: options.uiTesting3D ? Stub3DSource() : nil, player: .standIn)
        }
        #endif
        return Exercise3DService(source: Exercise3DStore.standard(), player: .live)
    }
}

#if DEBUG
/// UI tests (`-uiTesting3D`, `-uiTesting3DFails`): the barbell bench press has a 3D version that is already on the
/// phone. There are no files, because the stand-in players read none; Settings sees 12 MB until they are removed.
actor Stub3DSource: Exercise3DSource {
    static let exerciseId = "0025"
    private static let folder = FileManager.default.temporaryDirectory
    private var bytes = 12_000_000

    nonisolated func entry(for exerciseId: String) -> Exercise3DEntry? {
        guard exerciseId == Self.exerciseId else { return nil }
        return Exercise3DEntry(id: "barbell-bench-press", name: "Barbell Bench Press", frames: 108, fps: 30,
                               muscles: [.init(name: "Chest", share: 1)],
                               mistakes: [.init(id: "flare", region: "elbows", label: "Elbows flare out"),
                                          .init(id: "path", region: "chest", label: "Bar path drifts")])
    }

    nonisolated func readyFolder(for exerciseId: String) -> URL? { exerciseId == Self.exerciseId ? Self.folder : nil }

    func prepare(_ exerciseId: String, network: Exercise3DNetwork) async throws -> URL {
        guard let folder = readyFolder(for: exerciseId) else { throw Exercise3DError.unknownExercise }
        return folder
    }

    func keep(_ exerciseIds: Set<String>) async {}
    func removeDamagedFiles(of exerciseId: String) async {}
    func usedBytes() -> Int { bytes }
    func removeAll() { bytes = 0 }
}
#endif
