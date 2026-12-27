import Foundation

/// Which exercises have a 3D version and the files each one needs (`exercise-3d.json`). All files come from one
/// upstream commit, because a clip names its body by hash.
///
/// The paths become file names on the phone and the hashes are the only check on a download, so a list with anything
/// unexpected in it is refused as a whole.
struct Exercise3DManifest: Sendable {
    static let resourceName = "exercise-3d"

    enum Invalid: Error, Equatable {
        case baseURL
        case commit
        /// The path of the file that is wrong.
        case file(String)
        /// Our id of the exercise that is wrong.
        case exercise(String)
    }

    struct File: Decodable, Sendable {
        let size: Int
        let sha256: String
    }

    struct Item: Decodable, Sendable {
        let entry: Exercise3DEntry
        /// In download order: the clip is last.
        let files: [String]
        var clip: String { files[files.count - 1] }
    }

    private struct Contents: Decodable {
        let commit, baseURL: String
        let files: [String: File]
        let exercises: [String: Item]
    }

    let commit: String
    let files: [String: File]
    let exercises: [String: Item]
    private let baseURL: URL

    init(data: Data) throws {
        let contents = try JSONDecoder().decode(Contents.self, from: data)
        guard let base = URL(string: contents.baseURL), PhotoURLPolicy.httpsOnly.allows(base),
              contents.baseURL.hasSuffix("/") else { throw Invalid.baseURL }
        // The commit names a folder on the phone.
        guard contents.commit.wholeMatch(of: /[0-9a-f]{40}/) != nil else { throw Invalid.commit }
        for (path, file) in contents.files {
            guard path.wholeMatch(of: /(clips|rigs|equipment|skins)\/[A-Za-z0-9_-]+\.(bin|json|jpg)/) != nil,
                  file.size > 0, file.sha256.wholeMatch(of: /[0-9a-f]{64}/) != nil else { throw Invalid.file(path) }
        }
        for (id, item) in contents.exercises {
            guard item.files.allSatisfy({ contents.files[$0] != nil }),
                  item.files.firstIndex(where: { $0.hasPrefix("clips/") }) == item.files.count - 1
            else { throw Invalid.exercise(id) }
        }
        commit = contents.commit
        files = contents.files
        exercises = contents.exercises
        baseURL = base
    }

    /// The bundled list, or nil when it is missing or unreadable (the app then has no 3D anywhere).
    static func bundled(_ bundle: Bundle = .main) -> Exercise3DManifest? {
        do {
            guard let url = bundle.url(forResource: resourceName, withExtension: "json") else {
                throw CocoaError(.fileNoSuchFile)
            }
            return try Exercise3DManifest(data: Data(contentsOf: url))
        } catch {
            MediaLog.log.error("3D exercise list unreadable: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    func url(for path: String) -> URL { baseURL.appending(path: path) }
}
