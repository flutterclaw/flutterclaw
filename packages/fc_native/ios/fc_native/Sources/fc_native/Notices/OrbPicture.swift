import UIKit

/// The face of an agent for notifications and the share sheet, which take pictures and not views.
///
/// Core Graphics draws it with the processor, which an app may use in the background. The same
/// sphere as `Orb` in the widgets and in the app.
enum OrbPicture {
  private static var side: CGFloat { 180 }

  /// A stop of a gradient: a color, its opacity and where it is.
  private typealias Stop = (color: UIColor, opacity: CGFloat, location: CGFloat)

  /// Null for anything but three ARGB colors: the light side, the middle and the shadow side.
  static func png(_ colors: [UInt32]) -> Data? {
    guard colors.count == 3 else { return nil }
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let bounds = CGRect(x: 0, y: 0, width: side, height: side)
    return UIGraphicsImageRenderer(bounds: bounds, format: format).pngData { renderer in
      paint(renderer.cgContext, in: bounds, colors: colors.map(color))
    }
  }

  private static func color(_ argb: UInt32) -> UIColor {
    func part(_ shift: UInt32) -> CGFloat { CGFloat((argb >> shift) & 0xff) / 255 }
    return UIColor(red: part(16), green: part(8), blue: part(0), alpha: 1)
  }

  private static func paint(_ context: CGContext, in bounds: CGRect, colors: [UIColor]) {
    let light = colors[0]
    let middle = colors[1]
    let shade = colors[2]
    let radius = bounds.width / 2
    context.addEllipse(in: bounds)
    context.clip()

    /// One layer of light. Positions and lengths are in units of the radius.
    func wash(_ x: CGFloat, _ y: CGFloat, _ reach: CGFloat, _ stops: [Stop]) {
      let shades = stops.map { $0.color.withAlphaComponent($0.opacity).cgColor }
      guard
        let gradient = CGGradient(
          colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: shades as CFArray,
          locations: stops.map(\.location))
      else { return }
      let center = CGPoint(x: bounds.midX + x * radius, y: bounds.midY + y * radius)
      context.drawRadialGradient(
        gradient, startCenter: center, startRadius: 0, endCenter: center,
        endRadius: reach * radius,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    wash(-0.55, -0.60, 2.1, [(light, 1, 0), (middle, 1, 0.52), (shade, 1, 0.96)])
    wash(0.66, 0.56, 1.30, [(shade, 1, 0), (shade, 0.6, 0.42), (shade, 0, 1)])
    wash(-0.86, 0.52, 1.10, [(light, 0.85, 0), (light, 0, 1)])
    wash(
      1.25, -1.05, 1.95,
      [(.white, 0, 0.62), (.white, 0.34, 0.80), (.white, 0.06, 0.90), (.white, 0, 1)])
    wash(-0.16, -0.20, 1.24, [(.black, 0, 0.66), (.black, 0.22, 1)])
    wash(-0.44, -0.56, 0.78, [(.white, 0.62, 0), (.white, 0.22, 0.42), (.white, 0, 1)])
  }
}
