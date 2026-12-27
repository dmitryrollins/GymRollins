import CryptoKit
import Foundation
import RealityKit
import UIKit

// See docs/FORMAT.md. Offsets and lengths are bytes.
struct ExerciseAsset {
  struct Camera: Decodable {
    let center, from: SIMD3<Float>
    let height, width: Float
    let radius: Float?
  }
  /// A machine that stands still: name, position, and turn as a quaternion.
  struct Piece: Decodable {
    let name: String
    let place: [Float]
    init(from decoder: any Decoder) throws {
      var values = try decoder.unkeyedContainer()
      name = try values.decode(String.self)
      place = try (0..<7).map { _ in try values.decode(Float.self) }
    }
  }
  struct Header: Decodable {
    let layout: [String: [Int]]
    let counts, colors: [Int]
    let steps: [[Int]]?
    let fps: Int?
    let paths: [String: String]?
    let offsets: [String]?
    let timings: [String: String]?
    let overheadSwitch: String?
    let stationary, prop, rig, rigHash: String?
    let pieces: [Piece]?
    /// Machine parts that move as they are. Their places are in the section `<path>Rigid`.
    let rigid: [String]?
    /// Height of a water surface.
    let water: Float?
    let joints, propJoints: [String]?
    let shadows: [[Float]]?
    // Primitive type, width, depth, color, plus two endpoints for static parts.
    let parts: [[Float]]?
    let bounds: [SIMD3<Float>]?
    let camera: Camera?
    let guides: [String: Camera]?
  }

  let header: Header
  private let bytes: Data
  enum Failure: Error { case invalidAsset }

  /// A rig or a piece of equipment: `<file>.json` and `<file>.bin`.
  init(shared file: URL) throws {
    header = try JSONDecoder().decode(Header.self, from: Data(contentsOf: file.appendingPathExtension("json")))
    bytes = try Data(contentsOf: file.appendingPathExtension("bin"), options: .mappedIfSafe)
    guard header.counts.count == header.colors.count,
          header.layout["indices"]?.last == header.counts.reduce(0, +) * 2 else { throw Failure.invalidAsset }
  }

  init(clip: Data) throws {
    guard clip.count >= 16, clip.prefix(4) == Data("TTF1".utf8) else { throw Failure.invalidAsset }
    let start = Int(clip.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) }.littleEndian)
    guard start >= 16, start.isMultiple(of: 16), start < clip.count else { throw Failure.invalidAsset }
    header = try JSONDecoder().decode(Header.self, from: clip.subdata(in: 8..<start))
    guard header.rig != nil, header.rigHash != nil,
          ([header.rig, header.prop, header.stationary].compactMap({ $0 }) + (header.pieces ?? []).map(\.name) + (header.rigid ?? [])).allSatisfy({ !$0.isEmpty && !$0.contains("/") }),
          header.layout.values.allSatisfy({ $0.count == 2 && $0[0] >= 0 && $0[1] >= 0 && $0[0] <= clip.count - start - $0[1] }),
          !header.counts.isEmpty, header.counts.count == header.colors.count,
          header.counts.allSatisfy({ $0 >= 0 && $0 <= 2_000_000 && $0.isMultiple(of: 3) })
      else { throw Failure.invalidAsset }
    bytes = clip.subdata(in: start..<clip.count)
  }

  func verifyRig(_ hash: String?) throws {
    let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    guard digest == hash else { throw Failure.invalidAsset }
  }

  // A clip stores only highlighted triangle numbers. Reorder the shared
  // topology into material batches, keeping the same order for hit testing.
  func groupedIndices(rig: ExerciseAsset) throws -> [UInt16] {
    let source = try rig.array("indices", UInt16.self)
    let faces = try array("faces", UInt16.self).map(Int.init)
    let used = Set(faces)
    guard header.counts.reduce(0,+) == source.count,
          header.counts.dropFirst().reduce(0,+) == faces.count*3, used.count == faces.count,
          faces.allSatisfy({ $0 < source.count/3 }) else { throw Failure.invalidAsset }
    let order = (0..<source.count/3).filter { !used.contains($0) } + faces
    var result: [UInt16] = []
    result.reserveCapacity(source.count)
    for i in order { result.append(contentsOf: source[i*3..<i*3+3]) }
    return result
  }

  func array<T>(_ key: String, _: T.Type) throws -> [T] {
    guard let span = header.layout[key], span.count == 2,
          span[0] >= 0, span[1] >= 0, span[0] <= bytes.count - span[1],
          span[1] % MemoryLayout<T>.stride == 0 else { throw Failure.invalidAsset }
    // Section offsets are four-byte aligned, but SIMD4 needs sixteen.
    // Copy directly into aligned array storage before interpreting the bytes.
    let count = span[1] / MemoryLayout<T>.stride
    return Array<T>(unsafeUninitializedCapacity: count) { buffer, initialized in
      _ = bytes.copyBytes(to: UnsafeMutableRawBufferPointer(buffer), from: span[0]..<(span[0] + span[1]))
      initialized = count
    }
  }

  func points(_ key: String) throws -> [SIMD3<Float>] {
    let values = try array(key, Float.self)
    guard values.count % 3 == 0 else { throw Failure.invalidAsset }
    return stride(from: 0, to: values.count, by: 3).map { [values[$0], values[$0+1], values[$0+2]] }
  }
}

extension Transform {
  /// Position and turn, seven numbers.
  init(place: some Collection<Float>) {
    let v = Array(place)
    self.init(rotation: simd_normalize(simd_quatf(ix: v[3], iy: v[4], iz: v[5], r: v[6])), translation: [v[0], v[1], v[2]])
  }
}

@MainActor
final class ExerciseMesh {
  typealias Point = SIMD3<Float>
  private struct Vertex {
    var position: Point
    var normal: Point
  }
  let entity: ModelEntity
  let indices: [UInt16]
  let counts: [Int]
  private var materials: [PhysicallyBasedMaterial]
  private let mesh: LowLevelMesh

  init(_ asset: ExerciseAsset, count: Int, shading: TextureResource? = nil, rig: ExerciseAsset? = nil, studio: Studio? = nil) throws {
    if let rig { indices = try asset.groupedIndices(rig: rig) }
    else { indices = try asset.array("indices", UInt16.self) }
    counts = asset.header.counts
    guard indices.allSatisfy({ Int($0) < count }) else { throw ExerciseAsset.Failure.invalidAsset }
    var descriptor = LowLevelMesh.Descriptor(
      vertexCapacity: count,
      vertexAttributes: [
        .init(semantic: .position, format: .float3, offset: 0),
        .init(semantic: .normal, format: .float3, offset: MemoryLayout<Point>.stride),
      ],
      vertexLayouts: [.init(bufferIndex: 0, bufferStride: MemoryLayout<Vertex>.stride)],
      indexCapacity: indices.count, indexType: .uint16)
    if shading != nil {
      descriptor.vertexAttributes.append(.init(semantic: .uv0, format: .float2, layoutIndex: 1, offset: 0))
      descriptor.vertexLayouts.append(.init(bufferIndex: 1, bufferStride: 8))
    }
    let buffer = try LowLevelMesh(descriptor: descriptor)
    mesh = buffer
    indices.withUnsafeBytes { data in buffer.withUnsafeMutableIndices { $0.copyMemory(from: data) } }
    if shading != nil {
      let uv = try (rig ?? asset).array("uv", UInt16.self)
      guard uv.count == count * 2 else { throw ExerciseAsset.Failure.invalidAsset }
      buffer.withUnsafeMutableBytes(bufferIndex: 1) { raw in
        let out = raw.bindMemory(to: SIMD2<Float>.self)
        for i in 0..<count {
          out[i] = [Float(uv[2*i]) / 65535, 1 - Float(uv[2*i+1]) / 65535]
        }
      }
    }
    var offset = 0
    for (group, size) in counts.enumerated() {
      buffer.parts.append(.init(indexOffset: offset, indexCount: size, materialIndex: group,
        bounds: BoundingBox(min: [-2,-1,-2], max: [2,2,2])))
      offset += size * MemoryLayout<UInt16>.stride
    }
    materials = asset.header.colors.enumerated().map { group, rgb in
      if let studio { return studio.skin(shading.map { MaterialParameters.Texture($0) }) }
      let color = UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                          blue: CGFloat(rgb & 255) / 255, alpha: 1)
      var m = PhysicallyBasedMaterial()
      let texture = shading.map { MaterialParameters.Texture($0) }
      m.baseColor = .init(tint: color, texture: texture)
      m.emissiveColor = .init(color: color, texture: texture)
      m.emissiveIntensity = 0.13
      m.roughness = 0.72
      m.faceCulling = .none
      return m
    }
    entity = ModelEntity(mesh: try MeshResource(from: buffer), materials: materials)
  }

  convenience init(equipment asset: ExerciseAsset) throws {
    let points = try asset.points("positions")
    let normals = try asset.points("normals")
    guard points.count == normals.count else { throw ExerciseAsset.Failure.invalidAsset }
    try self.init(asset, count: points.count)
    mesh.withUnsafeMutableBytes(bufferIndex: 0) { raw in
      let out = raw.bindMemory(to: Vertex.self)
      for i in points.indices { out[i] = Vertex(position: points[i], normal: normals[i]) }
    }
  }

  // Reuse the texture when the palette changes. In particular, keep the
  // active guide and the selected muscle intact.
  func restyle(_ studio: Studio) {
    for group in materials.indices { materials[group] = studio.skin(materials[group].baseColor.texture) }
    entity.model?.materials = materials
  }

  // UVs and index buffers remain on the GPU for the lifetime of the scene.
  func update(_ points: [Point], normals: [Point], weld: [Int]) {
    mesh.withUnsafeMutableBytes(bufferIndex: 0) { raw in
      let out = raw.bindMemory(to: Vertex.self)
      for i in weld.indices {
        let j = weld[i]
        out[i] = Vertex(position: points[j], normal: normals[j])
      }
    }
  }
}

// A small second skin shares the body's welded vertex ids. Distances travel
// along the skin, so a wrist touching the chest cannot tint the chest.
@MainActor
private final class ExerciseSurface {
  typealias Point = SIMD3<Float>
  private struct Vertex {
    var position: Point
    var normal: Point
    var uv: SIMD2<Float>
  }

  let entity: ModelEntity
  private let buffer: LowLevelMesh
  private let ids: [Int]
  private var strength: [Float]
  private let materials: [PhysicallyBasedMaterial]
  private var good: Bool?

  convenience init(seeds: [UInt16], radius: Float, points: [Point], triangles: [Int]) throws {
    var distance = Array(repeating: Float.infinity, count: points.count)
    var frontier = seeds.map(Int.init)
    for i in frontier { distance[i] = 0 }
    var edges = Array(repeating: [Int](), count: points.count)
    for i in stride(from: 0, to: triangles.count, by: 3) {
      let a = triangles[i], b = triangles[i+1], c = triangles[i+2]
      edges[a].append(b)
      edges[b].append(c)
      edges[c].append(a)
    }
    while !frontier.isEmpty {
      var next: [Int] = []
      for a in frontier {
        for b in edges[a] {
          let d = distance[a] + simd_distance(points[a], points[b])
          if d < radius && d < distance[b] {
            distance[b] = d
            next.append(b)
          }
        }
      }
      frontier = next
    }

    try self.init(weights: distance.map { max(0, 1 - $0 / radius) }, triangles: triangles)
  }

  // Both overlays follow the same welded skin. Each vertex has one opacity,
  // even where two working muscles share a boundary.
  private init(weights: [Float], triangles: [Int], tint: Int? = nil) throws {
    var lookup = [Int: UInt16]()
    var vertices = [Int](), indices = [UInt16]()
    for i in stride(from: 0, to: triangles.count, by: 3) {
      let face = triangles[i..<(i+3)]
      guard face.contains(where: { weights[$0] > 0 }) else { continue }
      for id in face {
        if let index = lookup[id] {
          indices.append(index)
        } else {
          guard let index = UInt16(exactly: vertices.count) else { throw ExerciseAsset.Failure.invalidAsset }
          lookup[id] = index
          indices.append(index)
          vertices.append(id)
        }
      }
    }
    guard !indices.isEmpty else { throw ExerciseAsset.Failure.invalidAsset }
    ids = vertices
    strength = vertices.map { weights[$0] }
    let descriptor = LowLevelMesh.Descriptor(
      vertexCapacity: vertices.count,
      vertexAttributes: [
        .init(semantic: .position, format: .float3, offset: 0),
        .init(semantic: .normal, format: .float3, offset: MemoryLayout<Point>.stride),
        .init(semantic: .uv0, format: .float2, offset: 2 * MemoryLayout<Point>.stride)
      ],
      vertexLayouts: [.init(bufferIndex: 0, bufferStride: MemoryLayout<Vertex>.stride)],
      indexCapacity: indices.count, indexType: .uint16)
    let mesh = try LowLevelMesh(descriptor: descriptor)
    buffer = mesh
    indices.withUnsafeBytes { data in mesh.withUnsafeMutableIndices { $0.copyMemory(from: data) } }
    mesh.parts.append(.init(indexOffset: 0, indexCount: indices.count, materialIndex: 0,
      bounds: BoundingBox(min: [-2,-1,-2], max: [2,2,2])))
    let fade = try Self.gradient.get()
    if let tint {
      materials = [Self.muscleMaterial(tint, fade: fade)]
    } else {
      materials = [UIColor(red: 0.01, green: 0.82, blue: 0.45, alpha: 1),
                   UIColor(red: 1, green: 0.14, blue: 0.09, alpha: 1)].map { tint in
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: tint, texture: .init(fade))
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        material.emissiveColor = .init(color: tint)
        material.emissiveIntensity = 0.36
        material.roughness = 0.72
        return material
      }
    }
    entity = ModelEntity(mesh: try MeshResource(from: mesh), materials: [materials[0]])
  }

  private static func muscleMaterial(_ rgb: Int, fade: TextureResource) -> PhysicallyBasedMaterial {
    let tint = UIColor(red: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: 1)
    var m = PhysicallyBasedMaterial()
    m.baseColor = .init(tint: tint, texture: .init(fade))
    m.blending = .transparent(opacity: .init(floatLiteral: 0.8))
    m.emissiveColor = .init(color: tint)
    m.emissiveIntensity = 0.22
    m.roughness = 0.72
    m.specular = 0.12
    return m
  }

  func retint(_ rgb: Int) {
    if let fade = try? Self.gradient.get() {
      entity.model?.materials = [Self.muscleMaterial(rgb, fade: fade)]
    }
  }

  // Average incident faces, then diffuse across mesh edges only. Use the
  // inverse of the guide ramp at the plateau so smaller shares keep their
  // intended opacity. No per-frame distance calculations or texture uploads.
  static func muscleWeights(count: Int, triangles: [Int], groups: [Int],
                            opacity: [Float], selected: Int) -> [Float] {
    var weights = [Float](repeating: 0, count: count)
    var degree = weights
    var start = 0
    for (group, size) in groups.enumerated() {
      let visible = group > 0 && (selected == 0 || group == selected)
      let alpha = visible && opacity.indices.contains(group - 1) ? opacity[group - 1] : 0
      let t = min(1, max(0, alpha / 0.8))
      let level: Float = t == 0 ? 0 : 0.5 - sin(asin(1 - 2*t) / 3)
      for i in start..<(start + size) {
        weights[triangles[i]] += level
        degree[triangles[i]] += 1
      }
      start += size
    }
    for i in weights.indices {
      degree[i] = 1 / max(1, degree[i])
      weights[i] *= degree[i]
    }
    var next = [Float](repeating: 0, count: count)
    for _ in 0..<6 {
      for i in stride(from: 0, to: triangles.count, by: 3) {
        let a = triangles[i], b = triangles[i+1], c = triangles[i+2]
        let sum = (weights[a] + weights[b] + weights[c]) / 3
        next[a] += sum
        next[b] += sum
        next[c] += sum
      }
      for i in weights.indices {
        weights[i] = next[i] * degree[i]
        next[i] = 0
      }
    }
    return weights
  }

  convenience init(muscles: [Float], triangles: [Int], tint: Int) throws {
    try self.init(weights: muscles, triangles: triangles, tint: tint)
  }

  func selectMuscles(_ weights: [Float]) {
    for (i, id) in ids.enumerated() { strength[i] = weights[id] }
  }

  // A single alpha ramp softens the perimeter of every guidance region.
  private static let gradient = Result<TextureResource, Error> {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let image = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 4), format: format).image { renderer in
      for column in 0..<128 {
        let t = max(0, min(1, (CGFloat(column) - 5) / 114))
        UIColor.white.withAlphaComponent(t*t*(3-2*t)).setFill()
        renderer.fill(CGRect(x: column, y: 0, width: 1, height: 4))
      }
    }
    guard let cg = image.cgImage else { throw ExerciseAsset.Failure.invalidAsset }
    return try TextureResource(image: cg, options: .init(semantic: .color, mipmapsMode: .none))
  }

  func update(_ points: [Point], normals: [Point], correct: Bool, pulse: Float) {
    if correct != good {
      good = correct
      entity.model?.materials = [materials[correct ? 0 : 1]]
    }
    follow(points, normals: normals, pulse: pulse)
  }

  func follow(_ points: [Point], normals: [Point], pulse: Float? = nil) {
    buffer.withUnsafeMutableBytes(bufferIndex: 0) { raw in
      let out = raw.bindMemory(to: Vertex.self)
      for (i,id) in ids.enumerated() {
        let n = normals[id]
        let alpha: Float
        if let pulse {
          alpha = min(0.97, 0.02 + strength[i] * (0.82 + 0.42 * pulse))
        } else {
          alpha = (5.5 + 114 * strength[i]) / 128
        }
        out[i] = Vertex(position: points[id] + 0.0012*n, normal: n, uv: [alpha, 0.5])
      }
    }
  }
}

@MainActor
final class ExerciseClip {
  typealias Point = SIMD3<Float>
  // Three rows transform a preweighted homogeneous rest point. The
  // influence table is shared by every movement of this avatar.
  struct Joint {
    var x, y, z: SIMD4<Float>

    static let zero = Joint(x: .zero, y: .zero, z: .zero)

    var rotation: simd_quatf {
      simd_normalize(simd_quatf(simd_float3x3(rows: [
        Point(x.x,x.y,x.z), Point(y.x,y.y,y.z), Point(z.x,z.y,z.z)
      ])))
    }

    // Blend around the joint centre. Lerp of two rotation matrices shrinks
    // the cross section and collapses it entirely at a half turn.
    static func interpolate(_ a: Joint, _ b: Joint, fraction t: Float, pivot: Point) -> Joint {
      if t <= 0 { return a }
      if t >= 1 { return b }
      let q = simd_slerp(a.rotation, b.rotation, t)
      let r = simd_float3x3(q).transpose
      let p = SIMD4<Float>(pivot,1)
      let offset = a.apply(p) * (1-t) + b.apply(p) * t - q.act(pivot)
      return Joint(x: SIMD4(r[0],offset.x), y: SIMD4(r[1],offset.y), z: SIMD4(r[2],offset.z))
    }

    mutating func accumulate(_ a: Joint, _ b: Joint, fraction: Float, weight: Float) {
      x += (a.x + (b.x - a.x) * fraction) * weight
      y += (a.y + (b.y - a.y) * fraction) * weight
      z += (a.z + (b.z - a.z) * fraction) * weight
    }

    func apply(_ p: SIMD4<Float>) -> Point {
      [simd_dot(x,p), simd_dot(y,p), simd_dot(z,p)]
    }
  }
  struct Path {
    let positions: [Point]
    let samples: [Joint]
    let endpoints: [Point]
    let places: [Float]
    init(_ asset: ExerciseAsset, _ key: String, count: Int) throws {
      samples = try asset.array(key, Joint.self)
      if asset.header.prop != nil && asset.header.propJoints == nil {
        positions = try asset.points(key + "Bar")
      } else {
        positions = Array(repeating: .zero, count: samples.count / count)
      }
      let stride = (asset.header.parts ?? []).filter { $0.count == 4 }.count * 2
      endpoints = stride == 0 ? [] : try asset.points(key + "Parts")
      let machines = asset.header.rigid?.count ?? 0
      places = machines == 0 ? [] : try asset.array(key + "Rigid", Float.self)
      guard endpoints.count == stride * positions.count,
            places.count == 7 * machines * positions.count, places.allSatisfy(\.isFinite),
            endpoints.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }),
            positions.count >= 2, samples.count == positions.count * count else { throw ExerciseAsset.Failure.invalidAsset }
    }
  }

  let body: ExerciseMesh
  let fps: Int
  let steps: [[Int]]
  let depth: [Float]
  private let spans, bones: [UInt8]
  private let bind: [SIMD4<Float>]
  private let weld, triangles: [Int]
  private var joints: [Joint]
  private let pivots: [Point]
  private let restOrigins: [Point]
  private let armBlends: [Bool]
  private let restFrames: [simd_quatf]
  private let armRest: [Point]
  private let handBones: Set<Int>
  private var rigid: [Rigid]

  // Dual quaternion skinning in one common bind space. Only the blended
  // shoulder, upper arm and forearm vertices need this second path.
  struct Rigid {
    var real: SIMD4<Float>
    var dual: SIMD4<Float>
    init(_ joint: Joint, origin: Point, frame: simd_quatf = simd_quatf(real: 1, imag: .zero)) {
      let rotation = joint.rotation * frame.conjugate
      real = rotation.vector
      let t = Point(joint.x.w, joint.y.w, joint.z.w) - rotation.act(origin)
      dual = (simd_quatf(real: 0, imag: t) * rotation).vector * 0.5
    }
    init() {
      real = .zero
      dual = .zero
    }
    mutating func add(_ value: Rigid, weight: Float) {
      let w = simd_dot(real, value.real) < 0 ? -weight : weight
      real += w * value.real
      dual += w * value.dual
    }
    func transform(_ rest: Point) -> Point {
      let length = max(1e-8,simd_length(real))
      let rotation = simd_quatf(vector: real / length)
      let translation = (simd_quatf(vector: dual / length) * rotation.conjugate).imag * 2
      return rotation.act(rest) + translation
    }
  }
  // A joint-attached mesh follows the same blended hand as the skinned
  // avatar. Legacy single-bar clips keep their translation tracks.
  let propIndices: [Int]
  private var endpoints: [Point]
  private var places: [Float]
  private var moving: [ModelEntity] = []
  private var station: [ModelEntity] = []
  private var faded = Set<Int>()
  private let parts: [[Float]]
  private let primary: Path
  private let paths: [String: Path]
  private let offsets: [String: [Joint]]
  private let timings: [String: [Float]]
  private let overheadSwitch: String?
  var acceleratesTempo: Bool { timings["tempo"] == nil && paths["tempo"] != nil }
  // Keep small patches alive with this clip. Rapid switching can otherwise
  // release GPU resources while a previous render pass is still in flight.
  private var surfaces = [String: ExerciseSurface]()
  private var surface: ExerciseSurface?
  private var muscleSurface: ExerciseSurface?
  private var muscleOpacity: [Float] = []
  private var selectedMuscle = 0
  private var patches: [String: [UInt16]] = [:]
  private var points, normals: [Point]

  init(_ asset: ExerciseAsset, rig: ExerciseAsset, shading: TextureResource, studio: Studio? = nil) throws {
    let count = rig.header.joints?.count ?? 0
    let map = try rig.array("weld", UInt16.self).map(Int.init)
    spans = try rig.array("spans", UInt8.self)
    bones = try rig.array("bones", UInt8.self)
    bind = try rig.array("bind", SIMD4<Float>.self)
    guard count > 0, spans.reduce(0,{ $0 + Int($1) }) == bind.count,
          bind.count == bones.count, Int(bones.max() ?? 0) < count,
          (map.max() ?? 0) < spans.count else { throw ExerciseAsset.Failure.invalidAsset }
    let names = rig.header.joints ?? []
    let female = asset.header.rig?.hasSuffix("-female") == true
    let height: Float = female ? 1.71 : 1.82
    let bench = names.contains("spine")
    let binds = bind, indices = bones, ranges = spans
    // Original press rigs store the torso relative to 60% of body height.
    // The hand has its own sculpted local coordinates in both rig versions.
    let open = asset.header.rig?.contains("-palm-") == true
    let hands = Set(names.indices.filter { names[$0].hasPrefix("grip") })
    let frames = names.map { name -> simd_quatf in
      guard name.hasPrefix("grip") else { return simd_quatf(real: 1, imag: .zero) }
      let s: Float = name.hasSuffix("L") ? -1 : 1
      let along = simd_normalize(Point(s*(open ? 0.38 : (female ? 0.43 : 0.35)), -1, open ? 0.12 : 0.10))
      let side = simd_normalize(simd_cross(along,Point(0,0,open ? -1 : 1)))
      return simd_quatf(simd_float3x3(columns:(side,along,simd_cross(side,along))))
    }
    let origins = names.indices.map { j -> Point in
      let name = names[j]
      if hands.contains(j) {
        let s: Float = name.hasSuffix("L") ? -1 : 1
        let wrist = height * (female ? Point(s*0.184,0.541,0) : Point(s*0.212,0.520,-0.004))
        return wrist + frames[j].act(Point(0,0.09,open ? 0 : 0.015))
      }
      return bench && (name == "spine" || name == "pelvis") ? Point(0,0.6*height,0) : .zero
    }
    restOrigins = origins
    restFrames = frames
    handBones = hands
    pivots = names.map { key in
      let side: Float = key.hasSuffix("L") ? -1 : 1
      if key.hasPrefix("upper") {
        return height * (female ? Point(side*0.081,0.795,-0.039) : Point(side*0.106,0.782,-0.029))
      }
      if key.hasPrefix("fore") {
        return height * (female ? Point(side*0.132,0.646,-0.035) : Point(side*0.162,0.641,-0.032))
      }
      return .zero
    }
    var cursor = 0
    armBlends = ranges.map { size in
      defer { cursor += Int(size) }
      guard size > 1 else { return false }
      var arm = false
      for j in cursor..<(cursor+Int(size)) where binds[j].w > 0 {
        let name = names[Int(indices[j])]
        if name.hasPrefix("upper") || name.hasPrefix("fore") { arm = true }
      }
      return arm
    }
    // Convert local palm and body binds once, so a wrist can blend
    // between two rigid rotations in a single rest space.
    cursor = 0
    armRest = ranges.map { size in
      var point = Point.zero
      for _ in 0..<Int(size) {
        let b = binds[cursor], index = Int(indices[cursor])
        point += frames[index].act(Point(b.x,b.y,b.z)) + origins[index]*b.w
        cursor += 1
      }
      return point
    }
    rigid = Array(repeating: Rigid(), count: count)
    if let names = asset.header.propJoints {
      guard asset.header.prop != nil, (1...2).contains(names.count),
            Set(names).count == names.count else { throw ExerciseAsset.Failure.invalidAsset }
      propIndices = try names.map { name in
        guard let index = rig.header.joints?.firstIndex(of: name) else { throw ExerciseAsset.Failure.invalidAsset }
        return index
      }
    } else { propIndices = [] }
    parts = asset.header.parts ?? []
    guard parts.count <= 100, parts.allSatisfy({ part in
      (part.count == 4 || part.count == 10) && part.allSatisfy { $0.isFinite } &&
      (0...2).contains(part[0]) && (0.001...4).contains(part[1]) &&
      (0.001...4).contains(part[2]) && (0...16777215).contains(part[3])
    }) else { throw ExerciseAsset.Failure.invalidAsset }
    endpoints = Array(repeating: .zero, count: parts.filter { $0.count == 4 }.count * 2)
    places = Array(repeating: 0, count: 7 * (asset.header.rigid?.count ?? 0))
    weld = map
    body = try ExerciseMesh(asset, count: map.count, shading: shading, rig: rig, studio: studio)
    triangles = body.indices.map { map[Int($0)] }
    overheadSwitch = asset.header.overheadSwitch
    depth = try asset.array("depth", Float.self)
    let frameCount = depth.count
    guard let rate = asset.header.fps, let phases = asset.header.steps, !phases.isEmpty,
          phases.joined().allSatisfy({ (0..<frameCount).contains($0) }),
          let keys = asset.header.paths, let main = keys["good"],
          !phases[0].isEmpty, rate > 0, depth.allSatisfy({ (0...1).contains($0) }) else {
      throw ExerciseAsset.Failure.invalidAsset
    }
    timings = try (asset.header.timings ?? [:]).mapValues { key in
      let track = try asset.array(key, Float.self)
      guard track.count == frameCount, track.allSatisfy({ (0...1).contains($0) }) else {
        throw ExerciseAsset.Failure.invalidAsset
      }
      return track
    }
    fps = rate
    steps = phases
    primary = try Path(asset, main, count: count)
    paths = try keys.filter { $0.key != "good" }.mapValues { try Path(asset, $0, count: count) }
    var shifts: [String: [Joint]] = [:]
    for key in asset.header.offsets ?? [] {
      let offset = try asset.array(key, Joint.self)
      guard offset.count == count else { throw ExerciseAsset.Failure.invalidAsset }
      // Existing clips without intermediate poses use the two endpoints.
      let ramp = key + "Ramp"
      var samples = Array(repeating: Joint.zero, count: count)
      if asset.header.layout[ramp] != nil {
        let intermediate = try asset.array(ramp, Joint.self)
        guard intermediate.count.isMultiple(of: count) else { throw ExerciseAsset.Failure.invalidAsset }
        samples.append(contentsOf: intermediate)
      }
      samples.append(contentsOf: offset)
      shifts[key] = samples
    }
    offsets = shifts
    joints = Array(primary.samples.prefix(count))
    points = Array(repeating: .zero, count: spans.count)
    normals = Array(repeating: .zero, count: spans.count)
    for key in asset.header.layout.keys where key.hasSuffix("L") || key.hasSuffix("R") {
      let ids = try asset.array(key, UInt16.self)
      guard Int(ids.max() ?? 0) < spans.count else { throw ExerciseAsset.Failure.invalidAsset }
      patches[key] = ids
    }
  }

  // Share primitive meshes across the station. Only moving endpoints
  // require per-frame transforms. Curved paths use short linked segments.
  func installEquipment(on parent: Entity) {
    guard !parts.isEmpty else { return }
    var meshes = [Int: MeshResource]()
    var paints = [Int: PhysicallyBasedMaterial]()
    for part in parts {
      let shape = Int(part[0]), rgb = Int(part[3])
      if meshes[shape] == nil {
        switch shape {
        case 0: meshes[shape] = .generateCylinder(height: 1, radius: 0.5)
        case 1: meshes[shape] = .generateBox(size: 1, cornerRadius: 0.06)
        default: meshes[shape] = .generateSphere(radius: 0.5)
        }
      }
      if paints[rgb] == nil {
        var paint = PhysicallyBasedMaterial()
        paint.baseColor = .init(tint: UIColor(red: CGFloat(rgb >> 16)/255,
          green: CGFloat(rgb >> 8 & 255)/255, blue: CGFloat(rgb & 255)/255, alpha: 1))
        if rgb == 0xD4DCDE || rgb == 0xBAC1C2 {
          paint.metallic = 0.45
          paint.roughness = 0.29
        } else { paint.roughness = 0.72 }
        paints[rgb] = paint
      }
      let entity = ModelEntity(mesh: meshes[shape]!, materials: [paints[rgb]!])
      entity.scale = [part[1], 1, part[2]]
      if part.count == 4 { moving.append(entity) }
      else { align(entity, [part[4],part[5],part[6]], [part[7],part[8],part[9]]) }
      station.append(entity)
      parent.addChild(entity)
    }
  }

  // Only fade parts of the machine that cross the guide's line of sight.
  // Preserve the full station in the overview and when the user turns it.
  func revealGuide(center: Point?, direction: Point) {
    for (i, part) in station.enumerated() {
      var occluded = false
      if let center {
        let q = part.orientation.inverse
        let a = q.act(center + direction * 0.10 - part.position)
        let d = q.act(direction)
        let extent = part.scale * 0.5 + Point(repeating: 0.105)
        var start: Float = 0, end: Float = 6
        for axis in 0..<3 {
          if abs(d[axis]) < 1e-5 {
            if abs(a[axis]) > extent[axis] { end = -1 }
          } else {
            let u = (-extent[axis] - a[axis]) / d[axis]
            let v = (extent[axis] - a[axis]) / d[axis]
            start = max(start,min(u,v))
            end = min(end,max(u,v))
          }
        }
        occluded = start < end
      }
      if occluded && faded.insert(i).inserted {
        part.components.set(OpacityComponent(opacity: 0.20))
      } else if !occluded && faded.remove(i) != nil {
        part.components.remove(OpacityComponent.self)
      }
    }
  }

  private func align(_ entity: ModelEntity, _ a: Point, _ b: Point) {
    let length = simd_length(b-a)
    entity.isEnabled = length > 0.0001
    guard entity.isEnabled else { return }
    entity.transform = Transform(scale: [entity.scale.x, length, entity.scale.z],
      rotation: simd_quatf(from: [0,1,0], to: (b-a)/length), translation: (a+b)*0.5)
  }

  // Raise the bar before crossing the head. Sample joints, weights and
  // equipment at the same depth, even when retargeted while paused.
  func sampleDepth(_ mode: String, frame: Int, weights: [String: Float]) -> Float {
    let value = (timings[mode] ?? depth)[frame]
    guard let key = overheadSwitch, let amount = weights[key], amount > 0, amount < 1 else {
      return value
    }
    let t = min(1, min(amount, 1 - amount) / 0.29)
    return value * (1 - t*t*(3 - 2*t))
  }

  // Sample all active forms at the same rep frame, then skin the body once.
  // The grip and moving equipment always use the same path weights.
  func pose(_ frame: Int, weights: [String: Float]) -> Point {
    let n = joints.count
    for i in joints.indices { joints[i] = .zero }
    var position = Point.zero
    for i in endpoints.indices { endpoints[i] = .zero }
    for i in places.indices { places[i] = 0 }
    var total: Float = 0
    for (mode, weight) in weights where weight > 0 {
      let path = paths[mode] ?? primary
      let t = sampleDepth(mode, frame: frame, weights: weights) * Float(path.positions.count - 1)
      let index = min(Int(t), path.positions.count - 2)
      let delta = t - Float(index)
      let start = path.positions[index]
      position += (start + (path.positions[index+1] - start) * delta) * weight
      for i in 0..<n {
        let k = n * index + i
        let pivot = pivots[i]
        if pivot != .zero || handBones.contains(i) || propIndices.contains(i) {
          let sample = Joint.interpolate(path.samples[k], path.samples[k+n], fraction: delta, pivot: pivot)
          joints[i] = total == 0 ? sample : Joint.interpolate(joints[i], sample,
            fraction: weight / (total + weight), pivot: pivot)
        } else {
          joints[i].accumulate(path.samples[k], path.samples[k+n], fraction: delta, weight: weight)
        }
      }
      total += weight
      for i in endpoints.indices {
        let k = endpoints.count * index + i
        let a = path.endpoints[k], b = path.endpoints[k+endpoints.count]
        endpoints[i] += (a + (b-a)*delta) * weight
      }
      for i in places.indices {
        let k = places.count * index + i
        places[i] += (path.places[k] + (path.places[k+places.count] - path.places[k])*delta) * weight
      }
      if let ramp = offsets[mode] {
        let segments = ramp.count / n - 1
        let progress = weight * Float(segments)
        let segment = min(Int(progress), segments - 1)
        for i in 0..<n {
          let k = n * segment + i
          // The ramp already encodes the offset at this weight.
          joints[i].accumulate(ramp[k], ramp[k+n], fraction: progress - Float(segment), weight: 1)
        }
      }
    }
    for i in moving.indices { align(moving[i], endpoints[2*i], endpoints[2*i+1]) }
    for j in joints.indices { rigid[j] = Rigid(joints[j], origin: restOrigins[j], frame: restFrames[j]) }
    var cursor = 0
    for i in spans.indices {
      let end = cursor + Int(spans[i])
      if armBlends[i] {
        var blend = Rigid()
        while cursor < end {
          let j = Int(bones[cursor]), b = bind[cursor]
          blend.add(rigid[j], weight: b.w)
          cursor += 1
        }
        points[i] = blend.transform(armRest[i])
        continue
      }
      var p = Point.zero
      while cursor < end {
        p += joints[Int(bones[cursor])].apply(bind[cursor])
        cursor += 1
      }
      points[i] = p
    }
    for i in normals.indices { normals[i] = .zero }
    for i in stride(from: 0, to: triangles.count, by: 3) {
      let a = triangles[i], b = triangles[i+1], c = triangles[i+2]
      let normal = simd_cross(points[b]-points[a], points[c]-points[a])
      normals[a] += normal
      normals[b] += normal
      normals[c] += normal
    }
    for i in normals.indices where simd_length_squared(normals[i]) > 0 {
      normals[i] = simd_fast_normalize(normals[i])
    }
    body.update(points, normals: normals, weld: weld)
    if surface == nil { muscleSurface?.follow(points, normals: normals) }
    return position
  }

  /// Every skinned vertex and every moving part is a sensible distance away.
  var isIntact: Bool {
    (points + endpoints).allSatisfy { simd_length_squared($0) < 100 } && places.allSatisfy { abs($0) < 6 }
  }

  func propTransform(at index: Int) -> Transform {
    let joint = joints[index]
    // Remove scale/shear introduced by linear blends between hand rotations.
    let x = Point(joint.x.x, joint.y.x, joint.z.x)
    let y = Point(joint.x.y, joint.y.y, joint.z.y)
    let z = simd_cross(x, y)
    var transform = Transform()
    transform.translation = [joint.x.w, joint.y.w, joint.z.w]
    if simd_length_squared(x) > 1e-8 && simd_length_squared(z) > 1e-8 {
      let axis = simd_normalize(x), normal = simd_normalize(z)
      transform.rotation = simd_quatf(simd_float3x3(columns: (axis, simd_cross(normal, axis), normal)))
    }
    return transform
  }

  /// Where a machine part is, after `pose`.
  func machineTransform(at index: Int) -> Transform { Transform(place: places[7*index..<7*index+7]) }

  func guide(_ region: String, radius: Float, muscle: Int) {
    surface?.entity.isEnabled = false
    let key = "\(region) \(radius)"
    surface = surfaces[key]
    if surface == nil && !region.isEmpty && radius > 0 {
      let seeds = (patches[region+"L"] ?? []) + (patches[region+"R"] ?? [])
      if !seeds.isEmpty {
        surface = try? ExerciseSurface(seeds: seeds, radius: radius, points: points, triangles: triangles)
        if let surface {
          surfaces[key] = surface
          body.entity.addChild(surface.entity)
        }
      }
    }
    surface?.entity.isEnabled = true
    highlight(muscle)
  }

  private func muscleWeights(_ selected: Int) -> [Float] {
    ExerciseSurface.muscleWeights(count: points.count, triangles: triangles,
                                  groups: body.counts, opacity: muscleOpacity, selected: selected)
  }

  func setMusclePaint(rgb: Int, opacity: [Float]) {
    if opacity == muscleOpacity, let muscleSurface {
      muscleSurface.retint(rgb)
      return
    }
    muscleSurface?.entity.removeFromParent()
    muscleSurface = nil
    muscleOpacity = opacity
    guard opacity.contains(where: { $0 > 0 }) else { return }
    // Allocate the union once. A tap can isolate a muscle in the same buffer.
    let weights = muscleWeights(0)
    guard let overlay = try? ExerciseSurface(muscles: weights, triangles: triangles, tint: rgb) else { return }
    muscleSurface = overlay
    body.entity.addChild(overlay.entity)
    if selectedMuscle != 0 { overlay.selectMuscles(muscleWeights(selectedMuscle)) }
    highlight(selectedMuscle)
  }

  func highlight(_ muscle: Int) {
    let changed = selectedMuscle != muscle
    selectedMuscle = muscle
    guard let overlay = muscleSurface else { return }
    if changed { overlay.selectMuscles(muscleWeights(muscle)) }
    overlay.entity.isEnabled = surface == nil
    if surface == nil { overlay.follow(points, normals: normals) }
  }

  func updateGuide(correct: Bool, pulse: Float) {
    surface?.update(points, normals: normals, correct: correct, pulse: pulse)
  }

  // Intersect only on tap. Dynamic collision meshes would otherwise have to
  // be rebuilt for every pose. The nearest surface determines the muscle.
  func hit(origin: Point, direction: Point) -> Int {
    var best = Float.infinity, group = 0, start = 0
    for (index,count) in body.counts.enumerated() {
      for i in stride(from: start, to: start + count, by: 3) {
        let a = points[triangles[i]], ab = points[triangles[i+1]]-a, ac = points[triangles[i+2]]-a
        let p = simd_cross(direction, ac), det = simd_dot(ab,p)
        if abs(det) < 1e-10 { continue }
        let s = origin - a, u = simd_dot(s,p)/det
        if u < 0 || u > 1 { continue }
        let q = simd_cross(s,ab), v = simd_dot(direction,q)/det
        if v < 0 || u+v > 1 { continue }
        let distance = simd_dot(ac,q)/det
        if distance > 0 && distance < best { best = distance; group = index }
      }
      start += count
    }
    return group
  }
}
