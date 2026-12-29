import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import GymRollins

/// Answers the store's requests without the network and records them. A held path isn't answered until `release`, so a
/// test can act while a download is in progress.
final class Stub3DURLProtocol: URLProtocol {
    enum Reply: Sendable { case ok(Data), status(Int), offline }
    /// URLSession's own objects, only passed from its thread to the test's.
    private struct Waiting: @unchecked Sendable { let request: Stub3DURLProtocol }
    private struct State {
        var requests: [URLRequest] = []
        var held: Set<String> = []
        var waiting: [String: Waiting] = [:]
        var reply: @Sendable (String, URLRequest) -> Reply = { _, _ in .offline }
    }
    private static let state = Mutex(State())

    static func reset(holding held: Set<String> = [], _ reply: @escaping @Sendable (String, URLRequest) -> Reply) {
        state.withLock { $0 = State(held: held, reply: reply) }
    }

    /// Forgets the recorded requests and keeps the answers.
    static func forget() { state.withLock { $0.requests = [] } }
    static var requests: [URLRequest] { state.withLock { $0.requests } }
    static var paths: [String] { requests.map(path) }

    /// `clips/a.bin` from the whole address.
    static func path(_ request: URLRequest) -> String {
        request.url?.pathComponents.suffix(2).joined(separator: "/") ?? ""
    }

    /// Answers the held request, and any later one for the same path straight away.
    static func release(_ path: String, _ reply: Reply? = nil) {
        let (waiting, planned) = state.withLock { state in
            state.held.remove(path)
            return (state.waiting.removeValue(forKey: path), state.reply)
        }
        guard let request = waiting?.request else { return }
        request.answer(reply ?? planned(path, request.request))
    }

    static func waitForRequest(_ path: String) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !paths.contains(path) {
            try #require(ContinuousClock.now < deadline, "no request for \(path)")
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = Self.path(request)
        let waiting = Waiting(request: self)
        let request = request
        let reply = Self.state.withLock { state -> Reply? in
            state.requests.append(request)
            if state.held.contains(path) {
                state.waiting[path] = waiting
                return nil
            }
            return state.reply(path, request)
        }
        if let reply { answer(reply) }
    }

    override func stopLoading() {}

    private func answer(_ reply: Reply) {
        guard case .offline = reply else {
            var status = 200
            var body = Data("<html>".utf8)
            if case .ok(let data) = reply { body = data }
            if case .status(let code) = reply { status = code }
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
}

/// Downloading, checking and keeping the 3D files, with small made-up ones.
@Suite(.serialized) final class Exercise3DStoreTests {
    /// Every made-up file has this many bytes, so limits read as a number of files.
    private static let fileSize = 1_000
    private static let skin = "skins/male.jpg"
    private static let bar = "equipment/bar.bin"
    private static let bench = "equipment/bench.bin"
    private static let benchClip = "clips/bench.bin"
    private static let squatClip = "clips/squat.bin"
    private static let curlClip = "clips/curl.bin"
    /// `skin` is in all of them, `bar` in two.
    private static let library = [
        "bench": [skin, bench, benchClip],
        "squat": [skin, bar, squatClip],
        "curl": [skin, bar, curlClip],
        "bench-copy": [skin, benchClip]
    ]
    private static let commit = String(repeating: "ab", count: 20)

    private static func body(_ path: String) -> Data {
        Data((path + String(repeating: ".", count: fileSize)).utf8.prefix(fileSize))
    }

    private static func manifest(commit: String = commit) throws -> Exercise3DManifest {
        var files: [String: Any] = [:]
        for path in Set(library.values.joined()) {
            let hash = SHA256.hash(data: body(path)).map { String(format: "%02x", $0) }.joined()
            files[path] = ["size": fileSize, "sha256": hash]
        }
        let exercises = library.mapValues { paths -> [String: Any] in
            ["files": paths, "entry": ["id": "x", "name": "X", "frames": 1, "fps": 30, "muscles": [], "mistakes": []]]
        }
        return try Exercise3DManifest(data: JSONSerialization.data(withJSONObject: [
            "commit": commit, "baseURL": "https://cdn.example.com/lib@\(commit)/data/",
            "files": files, "exercises": exercises
        ]))
    }

    /// A space in the path, as in "Application Support".
    private let root = FileManager.default.temporaryDirectory
        .appending(path: "store 3d \(UUID().uuidString)/Exercise3D", directoryHint: .isDirectory)

    deinit { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }

    private var folder: URL { root.appending(path: Self.commit, directoryHint: .isDirectory) }

    private func makeStore(commit: String = commit, maxFiles: Int = 1_000) throws -> Exercise3DStore {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Stub3DURLProtocol.self]
        return Exercise3DStore(manifest: try Self.manifest(commit: commit), session: URLSession(configuration: config),
                               root: root, maxBytes: maxFiles * Self.fileSize)
    }

    private static func serveAll(holding held: Set<String> = []) {
        Stub3DURLProtocol.reset(holding: held) { path, _ in .ok(body(path)) }
    }

    private func isStored(_ path: String) -> Bool { FileManager.default.fileExists(atPath: file(path)) }
    private func file(_ path: String) -> String { folder.appending(path: path).path(percentEncoded: false) }

    /// Sets when an exercise was last used.
    private func age(_ clip: String, days: Double) throws {
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -days * 86_400)],
                                              ofItemAtPath: file(clip))
    }

    /// Waits until `count` calls are preparing the exercise. The store doesn't pause between counting a call and
    /// waiting for the first missing file, so by then the call has joined that file's download.
    private func waitForCallers(_ count: Int, of exerciseId: String, in store: Exercise3DStore) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while await store.preparing[exerciseId] != count {
            try #require(ContinuousClock.now < deadline, "\(count) callers of \(exerciseId)")
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: Downloading

    @Test func downloadsOnceThenReadyWithoutNetwork() async throws {
        Self.serveAll()
        let store = try makeStore()
        #expect(store.entry(for: "bench")?.name == "X")
        #expect(store.readyFolder(for: "bench") == nil)
        let ready = try await store.prepare("bench", network: .any)
        #expect(Stub3DURLProtocol.paths == [Self.skin, Self.bench, Self.benchClip], "the clip comes last")
        #expect(try Data(contentsOf: ready.appending(path: Self.bench)) == Self.body(Self.bench))

        Stub3DURLProtocol.reset { _, _ in .offline }
        #expect(store.readyFolder(for: "bench") == ready)
        #expect(try await store.prepare("bench", network: .any) == ready)
        // The next launch.
        #expect(try makeStore().readyFolder(for: "bench") == ready)
        #expect(Stub3DURLProtocol.requests.isEmpty)
    }

    @Test func anExerciseWithout3DIsRefusedWithoutARequest() async throws {
        Self.serveAll()
        let store = try makeStore()
        #expect(store.entry(for: "yoga") == nil)
        #expect(store.readyFolder(for: "yoga") == nil)
        await #expect(throws: Exercise3DError.unknownExercise) { try await store.prepare("yoga", network: .any) }
        #expect(Stub3DURLProtocol.requests.isEmpty)
    }

    @Test func aWrongHashIsNeverStored() async throws {
        Stub3DURLProtocol.reset { path, _ in .ok(path == Self.bench ? Data(count: Self.fileSize) : Self.body(path)) }
        let store = try makeStore()
        await #expect(throws: Exercise3DError.wrongContent(Self.bench)) {
            try await store.prepare("bench", network: .any)
        }
        #expect(!isStored(Self.bench))
        #expect(!isStored(Self.benchClip))
        #expect(store.readyFolder(for: "bench") == nil)
    }

    @Test func aWrongSizeIsNeverStored() async throws {
        Stub3DURLProtocol.reset { path, _ in .ok(path == Self.bench ? Self.body(path) + Data([1]) : Self.body(path)) }
        let store = try makeStore()
        await #expect(throws: Exercise3DError.wrongContent(Self.bench)) {
            try await store.prepare("bench", network: .any)
        }
        #expect(!isStored(Self.bench))
        #expect(store.readyFolder(for: "bench") == nil)
    }

    @Test func anErrorPageIsNeverStored() async throws {
        Stub3DURLProtocol.reset { _, _ in .status(404) }
        let store = try makeStore()
        await #expect(throws: Exercise3DError.badResponse(404)) { try await store.prepare("bench", network: .any) }
        #expect(!isStored(Self.skin))
    }

    @Test func anInterruptedDownloadIsNotReadyAndResumes() async throws {
        Stub3DURLProtocol.reset { path, _ in path == Self.bench ? .offline : .ok(Self.body(path)) }
        let store = try makeStore()
        await #expect(throws: (any Error).self) { try await store.prepare("bench", network: .any) }
        #expect(store.readyFolder(for: "bench") == nil)

        Self.serveAll()
        let ready = try await store.prepare("bench", network: .any)
        #expect(Stub3DURLProtocol.paths == [Self.bench, Self.benchClip])
        #expect(store.readyFolder(for: "bench") == ready)
    }

    @Test func aMissingOrCutShortFileIsRepaired() async throws {
        Self.serveAll()
        let store = try makeStore()
        try await store.prepare("bench", network: .any)

        try FileManager.default.removeItem(atPath: file(Self.skin))
        #expect(store.readyFolder(for: "bench") == nil, "the clip alone isn't enough")
        Stub3DURLProtocol.forget()
        try await store.prepare("bench", network: .any)
        #expect(Stub3DURLProtocol.paths == [Self.skin])

        try Data([1, 2]).write(to: folder.appending(path: Self.bench))
        #expect(store.readyFolder(for: "bench") == nil)
        Stub3DURLProtocol.forget()
        try await store.prepare("bench", network: .any)
        #expect(Stub3DURLProtocol.paths == [Self.bench])
        #expect(store.readyFolder(for: "bench") != nil)
    }

    /// The size is right, so only the hash can tell.
    @Test(arguments: [bench, skin, benchClip]) func aDamagedFileIsDownloadedAgain(_ damaged: String) async throws {
        Self.serveAll()
        let store = try makeStore()
        try await store.prepare("bench", network: .any)
        try Data(count: Self.fileSize).write(to: folder.appending(path: damaged))
        #expect(store.readyFolder(for: "bench") != nil)

        await store.removeDamagedFiles(of: "bench")
        for path in [Self.skin, Self.bench, Self.benchClip] { #expect(isStored(path) == (path != damaged), "\(path)") }
        #expect(store.readyFolder(for: "bench") == nil)
        Stub3DURLProtocol.forget()
        let ready = try await store.prepare("bench", network: .any)
        #expect(Stub3DURLProtocol.paths == [damaged])
        #expect(try Data(contentsOf: ready.appending(path: damaged)) == Self.body(damaged))
    }

    /// The player can fail for other reasons too.
    @Test func goodFilesStayAfterAPlayerError() async throws {
        Self.serveAll()
        let store = try makeStore()
        try await store.prepare("bench", network: .any)
        try await store.prepare("squat", network: .any)
        await store.removeDamagedFiles(of: "bench")
        await store.removeDamagedFiles(of: "yoga")
        #expect(store.readyFolder(for: "bench") != nil)
        #expect(store.readyFolder(for: "squat") != nil)
    }

    // MARK: Sharing a download

    @Test func twoExercisesShareOneBodyDownload() async throws {
        Self.serveAll(holding: [Self.skin])
        let store = try makeStore()
        async let bench = store.prepare("bench", network: .any)
        async let squat = store.prepare("squat", network: .any)
        try await Stub3DURLProtocol.waitForRequest(Self.skin)
        try await waitForCallers(1, of: "bench", in: store)
        try await waitForCallers(1, of: "squat", in: store)
        Stub3DURLProtocol.release(Self.skin)
        _ = try await (bench, squat)
        #expect(Stub3DURLProtocol.paths.count { $0 == Self.skin } == 1)
        #expect(Stub3DURLProtocol.paths.count == 5)
    }

    @Test func openingDoesNotInheritAnUnmeteredFailure() async throws {
        Self.serveAll(holding: [Self.skin])
        let store = try makeStore()
        let ahead = Task { try await store.prepare("bench", network: .unmeteredOnly) }
        try await Stub3DURLProtocol.waitForRequest(Self.skin)
        let opened = Task { try await store.prepare("bench", network: .any) }
        try await waitForCallers(2, of: "bench", in: store)
        #expect(Stub3DURLProtocol.paths == [Self.skin], "the second caller joined")
        Stub3DURLProtocol.release(Self.skin, .offline)

        await #expect(throws: (any Error).self) { try await ahead.value }
        #expect(try await opened.value == store.readyFolder(for: "bench"))
        let skins = Stub3DURLProtocol.requests.filter { Stub3DURLProtocol.path($0) == Self.skin }
        #expect(skins.map(\.allowsExpensiveNetworkAccess) == [false, true])
    }

    @Test func unmeteredRequestsRefuseMobileAndLowData() async throws {
        Self.serveAll()
        let store = try makeStore()
        try await store.prepare("bench", network: .unmeteredOnly)
        #expect(Stub3DURLProtocol.requests.count == 3)
        #expect(Stub3DURLProtocol.requests.allSatisfy {
            !$0.allowsExpensiveNetworkAccess && !$0.allowsConstrainedNetworkAccess
        })
        Stub3DURLProtocol.forget()
        try await store.prepare("squat", network: .any)
        #expect(Stub3DURLProtocol.requests.count == 2)
        #expect(Stub3DURLProtocol.requests.allSatisfy {
            $0.allowsExpensiveNetworkAccess && $0.allowsConstrainedNetworkAccess
        })
    }

    @Test func aCallerThatLeavesDoesNotStopTheOther() async throws {
        Self.serveAll(holding: [Self.skin])
        let store = try makeStore()
        let leaving = Task { try await store.prepare("bench", network: .any) }
        try await Stub3DURLProtocol.waitForRequest(Self.skin)
        let staying = Task { try await store.prepare("squat", network: .any) }
        try await waitForCallers(1, of: "squat", in: store)
        leaving.cancel()
        Stub3DURLProtocol.release(Self.skin)
        _ = try await staying.value
        await #expect(throws: CancellationError.self) { try await leaving.value }
        #expect(Stub3DURLProtocol.paths == [Self.skin, Self.bar, Self.squatClip])
    }

    // MARK: Eviction

    @Test func evictionTakesTheOldestUnkeptAndLeavesSharedFiles() async throws {
        Self.serveAll()
        let store = try makeStore(maxFiles: 5)
        try await store.prepare("bench", network: .any)
        try await store.prepare("squat", network: .any)   // five files with the shared skin
        try age(Self.benchClip, days: 1)
        try age(Self.squatClip, days: 2)
        try await store.prepare("curl", network: .any)    // six: one over

        #expect(store.readyFolder(for: "squat") == nil)
        #expect(!isStored(Self.squatClip))
        #expect(isStored(Self.bar), "curl still needs it")
        #expect(store.readyFolder(for: "bench") != nil)
        #expect(store.readyFolder(for: "curl") != nil)
    }

    @Test func evictionRemovesWhatOnlyTheEvictedExerciseUsed() async throws {
        Self.serveAll()
        let store = try makeStore(maxFiles: 5)
        try await store.prepare("bench", network: .any)
        try await store.prepare("squat", network: .any)
        try age(Self.benchClip, days: 2)
        try age(Self.squatClip, days: 1)
        try await store.prepare("curl", network: .any)
        #expect(!isStored(Self.benchClip))
        #expect(!isStored(Self.bench))
        #expect(isStored(Self.skin))
        #expect(store.readyFolder(for: "squat") != nil)
    }

    @Test func openingAgainMakesAnExerciseTheNewest() async throws {
        Self.serveAll()
        let store = try makeStore(maxFiles: 5)
        try await store.prepare("bench", network: .any)
        try await store.prepare("squat", network: .any)
        try age(Self.benchClip, days: 1)
        try age(Self.squatClip, days: 2)
        try await store.prepare("squat", network: .any)
        try await store.prepare("curl", network: .any)
        #expect(store.readyFolder(for: "squat") != nil)
        #expect(store.readyFolder(for: "bench") == nil)
    }

    @Test func keptExercisesSurviveOverTheLimit() async throws {
        Self.serveAll()
        let store = try makeStore(maxFiles: 1)
        await store.keep(["bench", "squat"])
        try await store.prepare("bench", network: .any)
        try await store.prepare("squat", network: .any)
        try age(Self.benchClip, days: 9)
        // Not kept, but the one just asked for: it stays until something else needs the room.
        try await store.prepare("curl", network: .any)
        #expect(store.readyFolder(for: "bench") != nil)
        #expect(store.readyFolder(for: "squat") != nil)
        #expect(store.readyFolder(for: "curl") != nil)

        await store.keep(["bench"])
        #expect(store.readyFolder(for: "bench") != nil)
        #expect(store.readyFolder(for: "squat") == nil)
        #expect(store.readyFolder(for: "curl") == nil)
        #expect(!isStored(Self.bar))
    }

    /// Two of our exercises can have the same upstream movement.
    @Test func aClipAKeptExerciseSharesIsNotEvicted() async throws {
        Self.serveAll()
        let store = try makeStore(maxFiles: 1)
        await store.keep(["bench-copy"])
        try await store.prepare("bench", network: .any)
        await store.keep(["bench-copy"])
        #expect(store.readyFolder(for: "bench-copy") != nil)
    }

    @Test func evictionLeavesWhatAnotherPrepareStillNeeds() async throws {
        Self.serveAll()
        let store = try makeStore(maxFiles: 1)
        try await store.prepare("squat", network: .any)
        // Curl finds the skin and the bar on disk and waits for its clip while the rest is evicted around it.
        Self.serveAll(holding: [Self.curlClip])
        let curl = Task { try await store.prepare("curl", network: .any) }
        try await Stub3DURLProtocol.waitForRequest(Self.curlClip)
        try await store.prepare("bench", network: .any)
        #expect(!isStored(Self.squatClip))
        #expect(isStored(Self.skin))
        #expect(isStored(Self.bar))
        Stub3DURLProtocol.release(Self.curlClip)
        _ = try await curl.value
        #expect(store.readyFolder(for: "curl") != nil)
        #expect(Stub3DURLProtocol.paths.count { $0 == Self.bar } == 0)
    }

    /// The week is kept at launch and after every plan change, whatever is being opened at that moment.
    @Test func keepingTheWeekLeavesAnExerciseThatIsBeingOpened() async throws {
        Self.serveAll()
        let store = try makeStore(maxFiles: 1)
        try await store.prepare("bench", network: .any)
        Self.serveAll(holding: [Self.squatClip])
        let opened = Task { try await store.prepare("squat", network: .any) }
        try await Stub3DURLProtocol.waitForRequest(Self.squatClip)
        await store.keep([])
        #expect(!isStored(Self.benchClip))
        #expect(isStored(Self.skin))
        #expect(isStored(Self.bar))
        Stub3DURLProtocol.release(Self.squatClip)
        #expect(try await opened.value == store.readyFolder(for: "squat"))
    }

    @Test func keepingTheWeekTakesTheOneJustOpenedLast() async throws {
        Self.serveAll()
        let store = try makeStore(maxFiles: 4)
        await store.keep(["bench", "squat"])
        try await store.prepare("squat", network: .any)
        try await store.prepare("bench", network: .any)   // five files, all kept
        try age(Self.benchClip, days: 2)
        try age(Self.squatClip, days: 3)
        try await store.prepare("squat", network: .any)   // opened again
        await store.keep([])
        #expect(store.readyFolder(for: "squat") != nil)
        #expect(store.readyFolder(for: "bench") == nil)
    }

    // MARK: The folder

    @Test func aNewCommitDeletesTheOldFolder() async throws {
        Self.serveAll()
        try await makeStore().prepare("bench", network: .any)
        let newCommit = String(repeating: "cd", count: 20)
        let updated = try makeStore(commit: newCommit)
        #expect(updated.readyFolder(for: "bench") == nil)
        try await updated.prepare("bench", network: .any)
        await updated.keep([])
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false)) == [newCommit])
        #expect(updated.readyFolder(for: "bench") != nil)
    }

    @Test func removeAllEmptiesTheFolder() async throws {
        Self.serveAll()
        let store = try makeStore()
        #expect(await store.usedBytes() == 0)
        try await store.removeAll()   // nothing there yet
        try await store.prepare("bench", network: .any)
        #expect(await store.usedBytes() == 3 * Self.fileSize)
        try await store.removeAll()
        #expect(await store.usedBytes() == 0)
        #expect(try FileManager.default.subpathsOfDirectory(atPath: root.path(percentEncoded: false)).isEmpty)
        #expect(store.readyFolder(for: "bench") == nil)

        try await store.prepare("bench", network: .any)
        #expect(store.readyFolder(for: "bench") != nil, "it can be downloaded again")
    }

    @Test(arguments: [Exercise3DNetwork.any, .unmeteredOnly])
    func removeAllStopsADownloadInProgress(_ network: Exercise3DNetwork) async throws {
        Self.serveAll(holding: [Self.bench])
        let store = try makeStore()
        let first = Task { try await store.prepare("bench", network: network) }
        try await Stub3DURLProtocol.waitForRequest(Self.bench)
        let joined = Task { try await store.prepare("bench", network: .any) }
        try await waitForCallers(2, of: "bench", in: store)
        try await store.removeAll()
        Stub3DURLProtocol.release(Self.bench)
        await #expect(throws: CancellationError.self) { try await first.value }
        await #expect(throws: CancellationError.self) { try await joined.value }
        #expect(await store.usedBytes() == 0)
        #expect(Stub3DURLProtocol.paths == [Self.skin, Self.bench], "nobody carries on after the removal")
    }

    @Test func theFolderIsNotBackedUp() async throws {
        Self.serveAll()
        let store = try makeStore()
        func isExcluded() throws -> Bool? {
            try URL(filePath: root.path(percentEncoded: false)).resourceValues(forKeys: [.isExcludedFromBackupKey])
                .isExcludedFromBackup
        }
        try await store.prepare("bench", network: .any)
        #expect(try isExcluded() == true)
        try await store.removeAll()
        try await store.prepare("bench", network: .any)
        #expect(try isExcluded() == true)
    }
}
