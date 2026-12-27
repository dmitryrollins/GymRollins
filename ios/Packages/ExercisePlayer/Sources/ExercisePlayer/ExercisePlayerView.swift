import UIKit
import RealityKit

// Form changes run on their own timeline so pausing a rep doesn't freeze
// the comparison. Retarget from the last displayed mix on a second tap.
struct ExerciseFormBlend {
  private(set) var weights: [String: Float] = ["good": 1]
  private var move: (from: [String: Float], to: String, last: CFTimeInterval)?
  private var elapsed: CFTimeInterval = 0
  var active: Bool { move != nil }

  mutating func select(_ mode: String, at time: CFTimeInterval, animated: Bool) {
    if !animated || weights[mode] == 1 {
      move = nil
      weights = [mode: 1]
    } else {
      elapsed = 0
      move = (weights, mode, time)
    }
  }

  mutating func advance(to time: CFTimeInterval) {
    guard let move else { return }
    // A slow render or a return from background must not skip the lift.
    elapsed += min(1.0 / 12, max(0, time - move.last))
    self.move?.last = max(move.last, time)
    let t = Float(elapsed / 0.6)
    if t >= 1 {
      weights = [move.to: 1]
      self.move = nil
      return
    }
    let amount = t*t*(3-2*t)
    weights = move.from.mapValues { $0 * (1 - amount) }
    weights[move.to, default: 0] += amount
  }
}

// Use the playback clock, not the rep's frame index, so loops and tempo
// changes never reset or accelerate the camera.
struct ExerciseAutoOrbit {
  private var last: CFTimeInterval?
  private var elapsed: CFTimeInterval = 0
  private var manual = false

  mutating func takeControl() { manual = true }

  mutating func pause() {
    last = nil
    elapsed = 0
  }

  mutating func advance(to time: CFTimeInterval) -> Float {
    guard !manual else { return 0 }
    let dt = min(1.0 / 12, max(0, time - (last ?? time)))
    last = time
    // Ease up to one revolution per minute, including after a guide closes.
    let speed = min(1, (elapsed + dt * 0.5) / 0.8)
    elapsed += dt
    return Float(dt * speed * 2 * .pi / 60)
  }
}

/// Plays one exercise. Drag to turn, pinch to zoom, tap a muscle to show only that one.
public final class ExercisePlayerView: UIView, UIGestureRecognizerDelegate {
  /// The exercise is on screen.
  public var onReady: (() -> Void)?
  public var onError: ((any Error) -> Void)?
  /// 1 is the first muscle of the exercise, 0 is none.
  public var onMuscle: ((Int) -> Void)?
  public var playing = true { didSet { updateClock() } }
  /// The mistake to look at. The camera goes to its place, or back to the whole body with nil.
  public var mistake: Exercise.Mistake? { didSet { if oldValue != mistake { selectGuide(previous: oldValue); showForm() } } }
  /// False shows the good form at the place of the `mistake`.
  public var wrong = true { didSet { showForm() } }
  private func showForm() { mode = wrong ? mistake?.id ?? "good" : "good" }
  private var form = ExerciseFormBlend()
  private var mode = "good" {
    didSet {
      guard oldValue != mode else { return }
      let animate = clip != nil && window != nil && !UIAccessibility.isReduceMotionEnabled
      form.select(mode, at: CACurrentMediaTime(), animated: animate)
      if animate { updateSurface() } else { renderPose() }
      updateClock()
    }
  }
  public var frameCount: Int { clip?.depth.count ?? 0 }
  public var currentFrame: Int {
    get { frameIndex }
    set {
      guard frameCount > 0 else { return }
      frameIndex = min(max(0, newValue), frameCount - 1)
      renderPose()
    }
  }

  private let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
  private let root = AnchorEntity(world: .zero)
  struct MusclePaint: Equatable {
    var rgb: Int = 0
    var opacity: [Float] = []
  }
  private var musclePaint = MusclePaint() {
    didSet {
      guard musclePaint != oldValue else { return }
      clip?.setMusclePaint(rgb: musclePaint.rgb, opacity: musclePaint.opacity)
    }
  }
  public var theme: ExerciseTheme = .softBlue {
    didSet {
      guard theme != oldValue, let clip else { return }
      let studio = Studio(theme: theme)
      clip.body.restyle(studio)
      setLighting(studio)
      placeCamera()
    }
  }
  private var studioBackdrop: ModelEntity?
  private var lights = [DirectionalLight]()
  private var contents = Entity()
  private let camera = PerspectiveCamera()
  private var clip: ExerciseClip?
  private var props: [ModelEntity] = []
  private var machines: [ModelEntity] = []
  private var clock: CADisplayLink?
  private var autoOrbit = ExerciseAutoOrbit()
  private var lastTime: CFTimeInterval?
  private var frameIndex = 0, muscle = 0
  private var loadID = 0
  private struct Angle {
    var center: SIMD3<Float>
    var yaw, pitch, height, width: Float
    var zoom: Float = 1

    init(_ camera: ExerciseAsset.Camera) {
      center = camera.center
      yaw = atan2(camera.from.x, camera.from.z)
      pitch = atan2(camera.from.y, hypot(camera.from.x, camera.from.z))
      height = camera.height
      width = camera.width
    }

    func toward(_ target: Angle, by t: Float) -> Angle {
      var result = self
      result.center += (target.center - center) * t
      let difference = target.yaw - yaw
      result.yaw += atan2(sin(difference), cos(difference)) * t
      result.pitch += (target.pitch - pitch) * t
      result.height += (target.height - height) * t
      result.width += (target.width - width) * t
      result.zoom += (target.zoom - zoom) * t
      return result
    }
  }

  private var guides = [String: ExerciseAsset.Camera]()
  private var angle, overview: Angle?
  private var limits: [SIMD3<Float>]?
  private var initial: Angle?
  private var transition: (start: Angle, end: Angle, time: CFTimeInterval)?

  public override init(frame: CGRect) {
    super.init(frame: frame)
    clipsToBounds = true
    view.environment.background = .color(UIColor(red: 0.956, green: 0.952, blue: 0.94, alpha: 1))
    view.renderOptions = [.disableMotionBlur, .disableDepthOfField, .disableHDR,
      .disableCameraGrain, .disablePersonOcclusion, .disableFaceMesh, .disableAREnvironmentLighting]
    view.isUserInteractionEnabled = false
    addSubview(view)
    root.addChild(camera)
    camera.camera.fieldOfViewInDegrees = 6
    for (intensity,position) in [(Float(1750),SIMD3<Float>(-2.5,5,3.5)),(750,[2,2,-3]),(480,[1,0,2])] {
      let light = DirectionalLight()
      light.light.intensity = intensity
      light.look(at: .zero, from: position, relativeTo: nil)
      lights.append(light)
      root.addChild(light)
    }
    view.scene.addAnchor(root)
    let pan = UIPanGestureRecognizer(target: self, action: #selector(orbit))
    pan.delegate = self
    pan.maximumNumberOfTouches = 1
    addGestureRecognizer(pan)
    addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinch)))
    addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
  }
  public required init?(coder: NSCoder) { nil }

  // Stop on finger down, before the pan threshold, tap hit test or pinch.
  // Keep the chosen angle for this exercise even after a pause/resume.
  public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
    autoOrbit.takeControl()
    return true
  }

  /// A drag turns the body only when it starts more sideways than up or down, so the page still scrolls.
  public static func startsTurn(velocity: CGPoint) -> Bool { abs(velocity.x) > abs(velocity.y) }

  /// A turn wins over scrolling and the system's swipe back. The swipe from the screen's edge keeps priority.
  public static func turnBeats(_ other: UIGestureRecognizer) -> Bool {
    other is UIPanGestureRecognizer && !(other is UIScreenEdgePanGestureRecognizer)
  }

  // UIKit also asks a view about the recognizers above it, such as the page's scrolling: judge only our own drag.
  public override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    guard gestureRecognizer.view === self, let pan = gestureRecognizer as? UIPanGestureRecognizer else {
      return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
    return Self.startsTurn(velocity: pan.velocity(in: self))
  }

  public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                         shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
    gestureRecognizer is UIPanGestureRecognizer && Self.turnBeats(other)
  }

  // A single transparent plane gives the equipment and feet contact shadows
  // without a real-time shadow pass or an AR plane detection session.
  private func floorShadow(_ spots: [[Float]]) throws -> ModelEntity? {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let image = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512), format: format).image { renderer in
      let context = renderer.cgContext
      func spot(x: CGFloat, z: CGFloat, radius: CGFloat, opacity: CGFloat) {
        let colors = [UIColor.black.withAlphaComponent(opacity).cgColor, UIColor.clear.cgColor] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil) else { return }
        let center = CGPoint(x: (x + 1.25)*204.8, y: (z + 1.25)*204.8)
        context.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                   endCenter: center, endRadius: radius*204.8, options: [])
      }
      for values in spots where values.count == 4 {
        spot(x: CGFloat(values[0]), z: CGFloat(values[1]), radius: CGFloat(values[2]), opacity: CGFloat(values[3]))
      }
    }
    guard let cg = image.cgImage else { return nil }
    let texture = try TextureResource(image: cg, options: .init(semantic: .color))
    var material = UnlitMaterial()
    material.color = .init(tint: .white, texture: .init(texture))
    material.blending = .transparent(opacity: .init(floatLiteral: 1))
    return ModelEntity(mesh: .generatePlane(width: 2.5, depth: 2.5), materials: [material])
  }

  /// The surface of a pool: see-through, so the body stays visible above and below it.
  private func water(at height: Float) -> ModelEntity {
    var material = PhysicallyBasedMaterial()
    material.baseColor = .init(tint: UIColor(red: 0.29, green: 0.64, blue: 0.85, alpha: 1))
    material.roughness = 0.15
    material.blending = .transparent(opacity: 0.32)
    material.faceCulling = .none
    let entity = ModelEntity(mesh: .generatePlane(width: 1.6, depth: 3.3), materials: [material])
    entity.position.y = height
    return entity
  }

  private func setLighting(_ studio: Studio) {
    studioBackdrop?.removeFromParent()
    studioBackdrop = nil
    view.environment.background = .color(studio.base)
    let intensities: [Float] = [1640, 1450, 410]
    for (i, light) in lights.enumerated() {
      light.light.intensity = intensities[i]
      light.light.color = i == 1 ? studio.rim : .white
    }
    if let panel = try? studio.backdrop() {
      camera.addChild(panel)
      studioBackdrop = panel
    }
  }

  /// Loads an exercise and starts it. A second call replaces the first.
  public func load(_ exercise: Exercise, _ sex: ExerciseSex, from library: ExerciseLibrary, accent: UIColor = .systemRed) {
    loadID += 1
    autoOrbit = ExerciseAutoOrbit()
    let id = loadID
    var (red, green, blue) = (CGFloat.zero, CGFloat.zero, CGFloat.zero)
    accent.resolvedColor(with: traitCollection).getRed(&red, green: &green, blue: &blue, alpha: nil)
    let rgb = [red, green, blue].reduce(0) { $0 << 8 | Int(255 * min(1, max(0, $1))) }
    let paint = MusclePaint(rgb: rgb, opacity: exercise.muscles.map { 0.8 * $0.share })
    let model = "\(exercise.id)-\(sex.rawValue)"
    Task { @MainActor [weak self] in
      do {
        let assets = try await Task.detached(priority: .userInitiated) { try library.assets(for: model) }.value
        let athlete = assets.clip
        let texture = try await TextureResource(contentsOf: library.skin(sex), options: .init(semantic: .color))
        guard let self, self.loadID == id else { return }
        self.musclePaint = paint
        self.muscle = 0
        guard let framing = athlete.header.camera else { throw ExerciseAsset.Failure.invalidAsset }
        self.guides = athlete.header.guides ?? [:]
        self.angle = Angle(framing)
        self.overview = self.angle
        self.initial = self.angle
        self.limits = athlete.header.bounds
        let studio = Studio(theme: self.theme)
        let clip = try ExerciseClip(athlete, rig: assets.rig, shading: texture, studio: studio)
        self.contents.removeFromParent()
        self.contents = Entity()
        self.root.addChild(self.contents)
        self.frameIndex = 0
        self.props = []
        clip.installEquipment(on: self.contents)
        clip.setMusclePaint(rgb: self.musclePaint.rgb, opacity: self.musclePaint.opacity)
        self.setLighting(studio)
        @MainActor func equipment(_ name: String) throws -> ModelEntity? {
          try assets.equipment[name].map { try ExerciseMesh(equipment: $0).entity }
        }
        if let entity = try athlete.header.prop.flatMap(equipment) {
          self.props.append(entity)
          if clip.propIndices.count == 2 { self.props.append(entity.clone(recursive: false)) }
        }
        if let entity = try athlete.header.stationary.flatMap(equipment) { self.contents.addChild(entity) }
        for piece in athlete.header.pieces ?? [] {
          guard let entity = try equipment(piece.name) else { continue }
          entity.transform = Transform(place: piece.place)
          self.contents.addChild(entity)
        }
        self.machines = try (athlete.header.rigid ?? []).compactMap(equipment)
        for part in self.machines { self.contents.addChild(part) }
        if let height = athlete.header.water {
          self.contents.addChild(self.water(at: height))
        } else if let spots = athlete.header.shadows, let shadow = try? self.floorShadow(spots) {
          self.contents.addChild(shadow)
        }
        self.clip = clip
        self.renderPose()
        self.contents.addChild(clip.body.entity)
        if self.mistake != nil { self.selectGuide(previous: nil) }
        for prop in self.props { self.contents.addChild(prop) }
        self.placeCamera()
        self.updateClock()
        // Keep the loading cover visible through RealityKit's first draw.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
          guard let self, self.loadID == id else { return }
          self.onReady?()
        }
      } catch {
        if self?.loadID == id { self?.onError?(error) }
      }
    }
  }

  public override func layoutSubviews() {
    super.layoutSubviews()
    view.frame = bounds
    placeCamera()
  }

  public override func didMoveToWindow() {
    super.didMoveToWindow()
    updateClock()
  }

  private func updateClock() {
    if !playing { lastTime = nil }
    if !playing || window == nil || mistake != nil || transition != nil { autoOrbit.pause() }
    guard playing || transition != nil || form.active, let clip, window != nil else {
      clock?.invalidate()
      clock = nil
      lastTime = nil
      return
    }
    guard clock == nil else { return }
    let clock = CADisplayLink(target: self, selector: #selector(tick))
    clock.preferredFramesPerSecond = clip.fps
    clock.add(to: .main, forMode: .common)
    self.clock = clock
  }

  @objc private func tick(_ link: CADisplayLink) {
    guard let clip else { return }
    if let move = transition {
      let t = Float(min(1, max(0, (link.timestamp - move.time) / 0.44)))
      angle = move.start.toward(move.end, by: t*t*(3-2*t))
      if t == 1 { transition = nil }
      placeCamera()
    } else if playing && mistake == nil && !UIAccessibility.isReduceMotionEnabled {
      let turn = autoOrbit.advance(to: link.timestamp)
      if turn > 0 {
        angle?.yaw += turn
        placeCamera()
      }
    }

    var needsPose = form.active
    if form.active { form.advance(to: link.timestamp) }
    if playing {
      let start = lastTime ?? link.timestamp
      // Ramp tempo continuously without jumping to a different rep.
      let cadence = clip.acceleratesTempo ? Double(form.weights["tempo"] ?? 0) : 0
      let rate = Double(clip.fps) * (1 + cadence)
      let advance = max(0, Int(((link.timestamp - start) * rate).rounded()))
      lastTime = start + Double(advance) / rate
      if advance > 0 {
        frameIndex = (frameIndex + advance) % clip.depth.count
        needsPose = true
      }
    }
    if needsPose { renderPose() }
    if !playing && transition == nil && !form.active { updateClock() }
  }

  private func renderPose() {
    guard let clip else { return }
    let position = clip.pose(frameIndex, weights: form.weights)
    if clip.propIndices.isEmpty {
      props.first?.position = position
    } else {
      for (entity, joint) in zip(props, clip.propIndices) {
        entity.transform = clip.propTransform(at: joint)
      }
    }
    for (i, part) in machines.enumerated() { part.transform = clip.machineTransform(at: i) }
    updateSurface()
    if mistake != nil && transition == nil { revealGuide() }
  }

  private func revealGuide() {
    let center = mistake.flatMap { guides[$0.id]?.center }
    clip?.revealGuide(center: center, direction: camera.orientation.act([0,0,1]))
  }

  private func updateSurface() {
    guard mistake != nil, let clip else { return }
    let phase = Float(frameIndex) / Float(clip.depth.count) * 8 * Float.pi
    let pulse: Float = UIAccessibility.isReduceMotionEnabled ? 0.55 : 0.5 + 0.5 * sin(phase)
    clip.updateGuide(correct: mode == "good", pulse: pulse)
  }

  // Frame once on selection. Changing form keeps the same comparison angle.
  private func selectGuide(previous: Exercise.Mistake?) {
    guard let clip, let start = angle else { return }
    if previous == nil { overview = start }
    let guide = mistake.flatMap { guides[$0.id] }
    clip.guide(mistake?.region ?? "", radius: guide?.radius ?? 0.08, muscle: muscle)
    updateSurface()
    guard let target = guide.map(Angle.init) ?? overview else { return }
    if UIAccessibility.isReduceMotionEnabled {
      transition = nil
      angle = target
      placeCamera()
    } else {
      transition = (start, target, CACurrentMediaTime())
    }
    updateClock()
  }

  private func placeCamera() {
    guard let angle, bounds.width > 0, bounds.height > 0 else { return }
    var center = angle.center
    let yaw = angle.yaw, pitch = angle.pitch
    let direction = SIMD3<Float>(sin(yaw)*cos(pitch),sin(pitch),cos(yaw)*cos(pitch))
    let ratio = Float(bounds.height / bounds.width)
    if let panel = studioBackdrop {
      let h = 2 * abs(panel.position.z) * tan(Float.pi/60) * 1.01
      panel.scale = [h / ratio, h, 1]
    }
    var height = max(angle.height, angle.width * ratio)
    // The authored framing applies at the starting angle. On orbit,
    // project the complete station and swept volume into the new axes.
    // Explicit guide close-ups and the user's pinch scale remain independent.
    if mistake == nil, let limits, limits.count == 2, let initial {
      let right = SIMD3<Float>(cos(yaw), 0, -sin(yaw))
      let up = simd_cross(direction,right)
      let delta = limits[1] - limits[0]
      let fit = max(simd_dot(simd_abs(right),delta)*ratio,simd_dot(simd_abs(up),delta))
      let turn = min(1, 3 * hypot(sin((yaw-initial.yaw)/2), sin((pitch-initial.pitch)/2)))
      let blend = turn * turn * (3 - 2 * turn)
      center += ((limits[0]+limits[1])*0.5 - center)*blend
      height += max(0,fit + 0.18 - height)*blend
    }
    let distance = height / (2 * tan(Float.pi / 60) * angle.zoom)
    camera.look(at: center, from: center + direction * distance, relativeTo: nil)
    if transition == nil { revealGuide() }
  }

  @objc private func orbit(_ pan: UIPanGestureRecognizer) {
    guard var angle else { return }
    let d = pan.translation(in: self)
    pan.setTranslation(.zero, in: self)
    transition = nil
    angle.yaw -= Float(d.x) * 0.013
    angle.pitch = min(1.56, max(-1.56, angle.pitch + Float(d.y) * 0.013))
    self.angle = angle
    updateClock()
    placeCamera()
  }

  @objc private func pinch(_ pinch: UIPinchGestureRecognizer) {
    guard var angle else { return }
    transition = nil
    angle.zoom = min(4, max(0.40, angle.zoom * Float(pinch.scale)))
    pinch.scale = 1
    self.angle = angle
    updateClock()
    placeCamera()
  }

  /// Shows one muscle, or all of them with 0.
  public func select(muscle index: Int) {
    muscle = index
    clip?.highlight(index)
  }

  @objc private func tap(_ tap: UITapGestureRecognizer) {
    guard let clip, let ray = view.ray(through: tap.location(in: view)) else { return }
    let hit = clip.hit(origin: ray.origin, direction: ray.direction)
    muscle = muscle == hit ? 0 : hit
    clip.highlight(muscle)
    onMuscle?(muscle)
  }
}
