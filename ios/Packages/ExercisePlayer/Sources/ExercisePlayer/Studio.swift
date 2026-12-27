import UIKit
import RealityKit

/// Colours of the body, the light and the backdrop.
public enum ExerciseTheme: String, CaseIterable, Sendable { case softBlue, softPink, silver, dark, darkest }

@MainActor
struct Studio {
  typealias Theme = ExerciseTheme

  private struct Palette {
    let edge, halo, middle, rim: Int
    let body: Int
  }

  let theme: Theme
  private let tones: Palette
  init(theme: Theme) {
    self.theme = theme
    switch theme {
    case .softBlue, .dark:
      let night = theme == .dark
      tones = Palette(edge: night ? 0x101724 : 0xeff4fa, halo: night ? 0x293f65 : 0xffffff,
        middle: night ? 0x192944 : 0xe2ecfa, rim: 0x73b0ff, body: 0xcad5e1)
    case .softPink:
      tones = Palette(edge: 0xecafc3, halo: 0xffdeea, middle: 0xf5c2d6, rim: 0xffa0cb, body: 0xded5d9)
    case .silver:
      tones = Palette(edge: 0xe9ebee, halo: 0xffffff, middle: 0xd3d8df, rim: 0xdfe9f3, body: 0xd3d7dd)
    case .darkest:
      tones = Palette(edge: 0x000000, halo: 0x39393b, middle: 0x19191a, rim: 0xffffff, body: 0xccccce)
    }
  }

  private func color(_ rgb: Int) -> UIColor {
    UIColor(red: CGFloat(rgb >> 16)/255, green: CGFloat(rgb >> 8 & 255)/255,
            blue: CGFloat(rgb & 255)/255, alpha: 1)
  }
  var base: UIColor { color(tones.edge) }
  var rim: UIColor { color(tones.rim) }

  func skin(_ texture: MaterialParameters.Texture?) -> PhysicallyBasedMaterial {
    var m = PhysicallyBasedMaterial()
    m.faceCulling = .none
    m.roughness = 0.49
    m.baseColor = .init(tint: color(tones.body), texture: texture)
    m.emissiveColor = .init(color: color(tones.body), texture: texture)
    m.emissiveIntensity = 0.07
    return m
  }

  private func plane(width: Float, height: Float, image: UIImage) throws -> ModelEntity {
    guard let cg = image.cgImage else { throw ExerciseAsset.Failure.invalidAsset }
    let texture = try TextureResource(image: cg, options: .init(semantic: .color))
    var material = UnlitMaterial(applyPostProcessToneMap: false)
    material.color = .init(tint: .white, texture: .init(texture))
    return ModelEntity(mesh: .generatePlane(width: width, height: height), materials: [material])
  }

  /// One camera-relative quad, sized to the six degree vertical field of view.
  /// No overlapping lights, blur passes or per-frame texture uploads.
  func backdrop() throws -> ModelEntity {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let image = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 768), format: format).image { renderer in
      let ctx = renderer.cgContext
      ctx.setFillColor(base.cgColor)
      ctx.fill(CGRect(x: 0, y: 0, width: 512, height: 768))
      let colors = [color(tones.halo), color(tones.middle), base]
      guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: colors.map(\.cgColor) as CFArray, locations: [0, 0.62, 1]) else { return }
      let center = CGPoint(x: 256, y: 368)
      ctx.scaleBy(x: 1.24, y: 1)
      let point = CGPoint(x: center.x / 1.24, y: center.y)
      ctx.drawRadialGradient(g, startCenter: point, startRadius: 0, endCenter: point, endRadius: 365, options: [])
    }
    let panel = try plane(width: 1, height: 1, image: image)
    panel.position.z = -90
    return panel
  }
}
