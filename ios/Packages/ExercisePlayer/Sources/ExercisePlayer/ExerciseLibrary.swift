import Foundation

public enum ExerciseSex: String, CaseIterable, Sendable { case male, female }

/// One entry of `catalog.json`.
public struct Exercise: Decodable, Identifiable, Hashable, Sendable {
  public struct Muscle: Decodable, Hashable, Sendable {
    public let name: String
    /// The hardest working muscle has 1.
    public let share: Float
  }
  public struct Mistake: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let region: String
    public let label: String
  }

  public let id: String
  public let name: String
  public let frames: Int
  public let fps: Int
  public let muscles: [Muscle]
  public let mistakes: [Mistake]
}

/// The `data` folder of this repository, or a copy with only the exercises you need.
public struct ExerciseLibrary: Sendable {
  public let folder: URL

  public init(folder: URL) {
    self.folder = folder
  }

  public func exercises() throws -> [Exercise] {
    try JSONDecoder().decode([Exercise].self, from: Data(contentsOf: folder.appending(path: "catalog.json")))
  }

  func skin(_ sex: ExerciseSex) -> URL {
    folder.appending(path: "skins/\(sex.rawValue).jpg")
  }

  struct Assets: Sendable {
    let clip, rig: ExerciseAsset
    /// Everything else the clip needs, by name.
    let equipment: [String: ExerciseAsset]
  }

  func assets(for model: String) throws -> Assets {
    let file = folder.appending(path: "clips/\(model).bin")
    let clip = try ExerciseAsset(clip: Data(contentsOf: file, options: .mappedIfSafe))
    guard let name = clip.header.rig else { throw ExerciseAsset.Failure.invalidAsset }
    let rig = try ExerciseAsset(shared: folder.appending(path: "rigs/\(name)"))
    try rig.verifyRig(clip.header.rigHash)
    let h = clip.header
    let names = Set([h.stationary, h.prop].compactMap { $0 } + (h.pieces ?? []).map(\.name) + (h.rigid ?? []))
    var equipment = [String: ExerciseAsset]()
    for name in names { equipment[name] = try ExerciseAsset(shared: folder.appending(path: "equipment/\(name)")) }
    return Assets(clip: clip, rig: rig, equipment: equipment)
  }
}
