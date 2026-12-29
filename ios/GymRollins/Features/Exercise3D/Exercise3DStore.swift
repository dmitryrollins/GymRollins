import CryptoKit
import Foundation

/// Which connections a 3D download may use.
enum Exercise3DNetwork: Sendable {
    /// The user is looking at the exercise.
    case any
    /// Fetching ahead: not over mobile data or a hotspot, and not in Low Data Mode.
    case unmeteredOnly
}

enum Exercise3DError: Error, Equatable {
    /// The exercise has no 3D version.
    case unknownExercise
    case badResponse(Int)
    /// The downloaded file isn't the one the manifest lists.
    case wrongContent(String)
    /// A file went missing while the others were fetched.
    case incomplete
}

/// The 3D exercises and their files. The app uses `Exercise3DStore`.
protocol Exercise3DSource: Sendable {
    func entry(for exerciseId: String) -> Exercise3DEntry?
    /// The folder to play from, or nil unless every file is there. Synchronous, so a screen can open in its final size.
    func readyFolder(for exerciseId: String) -> URL?
    /// Downloads what is missing and marks the exercise as just used.
    @discardableResult
    func prepare(_ exerciseId: String, network: Exercise3DNetwork) async throws -> URL
    /// The coming week's exercises, which are never evicted. Also deletes the files of other upstream commits.
    func keep(_ exerciseIds: Set<String>) async
    /// After the player failed on an exercise: checks its files again and deletes the damaged ones, so the next
    /// `prepare` downloads them.
    func removeDamagedFiles(of exerciseId: String) async
    func usedBytes() async -> Int
    /// Deletes every download. A `prepare` in progress ends with `CancellationError`; one that starts later downloads
    /// again. Fetching ahead may be waiting to start its next one, so the app removes through
    /// `AppEnvironment.remove3DDownloads()`, which stops it first.
    func removeAll() async throws
}

/// Keeps the 3D files in `<root>/<commit>/<path>`, the layout the player reads. Unlike the photos they aren't in
/// Caches: the system may empty that at any time, and the coming week has to play without signal.
///
/// A file only gets its final name once its size and hash are right, and an exercise's clip is fetched last. So a clip
/// on disk marks an exercise that was completed, and the clip's modification date says when it was last used.
actor Exercise3DStore: Exercise3DSource {
    static let defaultMaxBytes = 200 * 1_024 * 1_024

    private struct Download {
        let id: UUID
        let network: Exercise3DNetwork
        let task: Task<Void, any Error>
    }

    private let manifest: Exercise3DManifest
    private let session: URLSession
    private let root: URL
    /// This commit's files.
    private let folder: URL
    private let maxBytes: Int

    private var kept: Set<String> = []
    /// How many `prepare` calls are working on each exercise. Their files are never evicted. Readable so
    /// tests can tell when a caller has joined a download.
    private(set) var preparing: [String: Int] = [:]
    /// By path: most exercises share the body and the skin, and each is downloaded once however many callers wait.
    private var downloads: [String: Download] = [:]
    /// Goes up with every `removeAll`, so work started before one can tell and stop.
    private var generation = 0

    init(manifest: Exercise3DManifest, session: URLSession, root: URL, maxBytes: Int = defaultMaxBytes) {
        self.manifest = manifest
        self.session = session
        self.root = root
        self.folder = root.appending(path: manifest.commit, directoryHint: .isDirectory)
        self.maxBytes = maxBytes
    }

    /// The app's store, in Application Support. Nil when the manifest can't be read: no 3D anywhere.
    static func standard() -> Exercise3DStore? {
        guard let manifest = Exercise3DManifest.bundled() else { return nil }
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 20
        return Exercise3DStore(manifest: manifest, session: URLSession(configuration: config),
                               root: .applicationSupportDirectory.appending(path: "Exercise3D",
                                                                            directoryHint: .isDirectory))
    }

    // MARK: Looking up

    nonisolated func entry(for exerciseId: String) -> Exercise3DEntry? { manifest.exercises[exerciseId]?.entry }

    nonisolated func readyFolder(for exerciseId: String) -> URL? {
        guard let item = manifest.exercises[exerciseId], item.files.allSatisfy(isPresent) else { return nil }
        return folder
    }

    /// There with the right size. The hash was checked when the file was written, and is again if the player fails.
    private nonisolated func isPresent(_ path: String) -> Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: diskPath(path))
        return attributes?[.size] as? Int == manifest.files[path]?.size
    }

    private nonisolated func diskPath(_ path: String) -> String {
        folder.appending(path: path).path(percentEncoded: false)
    }

    // MARK: Downloading

    @discardableResult
    func prepare(_ exerciseId: String, network: Exercise3DNetwork) async throws -> URL {
        guard let item = manifest.exercises[exerciseId] else { throw Exercise3DError.unknownExercise }
        if let ready = readyFolder(for: exerciseId) {
            touch(item.clip)
            return ready
        }
        preparing[exerciseId, default: 0] += 1
        defer {
            let others = preparing[exerciseId, default: 1] - 1
            preparing[exerciseId] = others > 0 ? others : nil
        }
        let started = generation
        // One at a time and in order, so the clip is last and a failure keeps the files before it.
        for path in item.files {
            try await fetch(path, network: network, generation: started)
        }
        guard let ready = readyFolder(for: exerciseId) else { throw Exercise3DError.incomplete }
        touch(item.clip)
        // While this exercise still counts as being prepared, so it isn't the one to go.
        evictIfNeeded()
        return ready
    }

    /// Returns once the file is on disk, joining a download in progress if there is one.
    private func fetch(_ path: String, network: Exercise3DNetwork, generation started: Int) async throws {
        while true {
            try Task.checkCancellation()
            guard generation == started else { throw CancellationError() }
            if isPresent(path) { return }
            let running = downloads[path]
            let download = running ?? start(path, network: network)
            do {
                try await download.task.value
            } catch {
                guard generation == started else { throw CancellationError() }
                // A download that wasn't allowed mobile data says nothing about one that is.
                let joinedStricter = running?.network == .unmeteredOnly && network == .any
                guard joinedStricter else { throw error }
                continue
            }
            guard generation == started else { throw CancellationError() }
            return
        }
    }

    /// A task of its own: a caller that leaves doesn't stop the download for the others.
    private func start(_ path: String, network: Exercise3DNetwork) -> Download {
        let id = UUID()
        let task = Task {
            // Here and not in a caller, so nobody can join a download that has ended.
            defer { if downloads[path]?.id == id { downloads[path] = nil } }
            try await download(path, network: network)
        }
        let download = Download(id: id, network: network, task: task)
        downloads[path] = download
        return download
    }

    private func download(_ path: String, network: Exercise3DNetwork) async throws {
        var request = URLRequest(url: manifest.url(for: path))
        request.allowsExpensiveNetworkAccess = network == .any
        request.allowsConstrainedNetworkAccess = network == .any
        let (temporary, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: temporary) }
        // `removeAll` may have run meanwhile. There is no other suspension from here to the move.
        try Task.checkCancellation()
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Exercise3DError.badResponse(status) }
        guard let expected = manifest.files[path], try Self.matches(temporary, expected) else {
            throw Exercise3DError.wrongContent(path)
        }
        try store(temporary, at: path)
    }

    private static func matches(_ file: URL, _ expected: Exercise3DManifest.File) throws -> Bool {
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))
        // The size first: something far too big is never read into memory.
        guard attributes[.size] as? Int == expected.size else { return false }
        let hash = SHA256.hash(data: try Data(contentsOf: file))
        return hash.map { String(format: "%02x", $0) }.joined() == expected.sha256
    }

    private func store(_ temporary: URL, at path: String) throws {
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        // Everything here can be downloaded again. Set every time, since the folder may be new.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var root = root
        try root.setResourceValues(values)

        let file = folder.appending(path: path)
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Only a file of the wrong size can be in the way.
        if files.fileExists(atPath: diskPath(path)) { try files.removeItem(at: file) }
        try files.moveItem(at: temporary, to: file)
    }

    /// Marks an exercise as just used; eviction takes the least recently used first.
    private func touch(_ clip: String) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: diskPath(clip))
    }

    // MARK: Keeping and removing

    func keep(_ exerciseIds: Set<String>) {
        kept = exerciseIds
        deleteOtherCommits()
        evictIfNeeded()
    }

    func removeDamagedFiles(of exerciseId: String) {
        // One of the wrong size already counts as missing, and is replaced.
        for path in manifest.exercises[exerciseId]?.files ?? [] where isPresent(path) {
            let file = folder.appending(path: path)
            guard let expected = manifest.files[path], (try? Self.matches(file, expected)) != true else { continue }
            do {
                try FileManager.default.removeItem(at: file)
                MediaLog.log.error("Damaged 3D file \(path, privacy: .public) deleted")
            } catch {
                MediaLog.log.error("Damaged 3D file \(path, privacy: .public) not deleted: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func usedBytes() -> Int { Self.sizes(in: root).values.reduce(0, +) }

    func removeAll() throws {
        generation += 1
        for download in downloads.values { download.task.cancel() }
        downloads = [:]
        guard FileManager.default.fileExists(atPath: root.path(percentEncoded: false)) else { return }
        for item in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            try FileManager.default.removeItem(at: item)
        }
    }

    private func deleteOtherCommits() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))) ?? []
        for name in names where name != manifest.commit {
            do { try FileManager.default.removeItem(at: root.appending(path: name)) } catch {
                MediaLog.log.error("Old 3D files not deleted: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Over the limit, first removes files no exercise on disk needs (what is left of interrupted downloads), then
    /// whole exercises, least recently used first. An exercise's clip goes before its other files, so stopping halfway
    /// never leaves a clip that looks complete.
    private func evictIfNeeded() {
        var sizes = Self.sizes(in: folder)
        var total = sizes.values.reduce(0, +)
        guard total > maxBytes else { return }

        func remove(_ path: String) {
            do {
                try FileManager.default.removeItem(atPath: diskPath(path))
                total -= sizes.removeValue(forKey: path) ?? 0
            } catch {
                MediaLog.log.error("3D file \(path, privacy: .public) not evicted: \(error.localizedDescription, privacy: .public)")
            }
        }
        let inUse = kept.union(preparing.keys).compactMap { manifest.exercises[$0] }
        let needed = Set(inUse.flatMap(\.files))
        func removeUnneeded() {
            let complete = manifest.exercises.values.filter { sizes[$0.clip] != nil }
            let stillNeeded = needed.union(complete.flatMap(\.files))
            for path in sizes.keys where !stillNeeded.contains(path) { remove(path) }
        }

        removeUnneeded()
        // By clip, not by exercise: two of ours can have the same upstream movement.
        let clips = Set(manifest.exercises.values.map(\.clip)).subtracting(needed).filter { sizes[$0] != nil }
        let oldestFirst = clips.map { (path: $0, used: lastUsed($0)) }.sorted { $0.used < $1.used }
        for clip in oldestFirst where total > maxBytes {
            remove(clip.path)
            removeUnneeded()
        }
    }

    private func lastUsed(_ clip: String) -> Date {
        let attributes = try? FileManager.default.attributesOfItem(atPath: diskPath(clip))
        return attributes?[.modificationDate] as? Date ?? .distantPast
    }

    /// Every file under `folder` with its size, by path relative to it.
    private static func sizes(in folder: URL) -> [String: Int] {
        guard let files = FileManager.default.enumerator(atPath: folder.path(percentEncoded: false)) else { return [:] }
        var sizes: [String: Int] = [:]
        while let path = files.nextObject() as? String {
            guard let attributes = files.fileAttributes, attributes[.type] as? FileAttributeType == .typeRegular
            else { continue }
            sizes[path] = attributes[.size] as? Int ?? 0
        }
        return sizes
    }
}
