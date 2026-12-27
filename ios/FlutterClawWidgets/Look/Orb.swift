import SwiftUI
import WidgetKit

/// The orb of an agent: three colors that blend behind glass, lit from the top left.
///
/// The same sphere as in the app, at rest. Where the system paints in one color only, a ball made
/// of light and shade takes its place.
struct Orb: View {
  @Environment(\.widgetRenderingMode) private var renderingMode

  /// ARGB: light side, middle, shadow side.
  let colors: [UInt32]

  /// Drawn as a ring around the sphere when the agent waits for an answer.
  var ring: Color?

  var body: some View {
    Canvas { context, size in
      let side = min(size.width, size.height)
      let ringWidth = min(max(side * 0.055, 1.5), 7)
      let center = CGPoint(x: size.width / 2, y: size.height / 2)
      if let ring {
        let inset = ringWidth / 2
        context.stroke(
          Path(ellipseIn: Self.disc(at: center, radius: side / 2 - inset)),
          with: .color(ring), lineWidth: ringWidth)
      }
      let radius = side / 2 - (ring == nil ? 0 : ringWidth * 1.9)
      if renderingMode == .fullColor, colors.count == 3 {
        Self.paintSphere(context, at: center, radius: radius, colors: colors.map(Color.init(argb:)))
      } else {
        Self.paintShade(context, at: center, radius: radius)
      }
    }
    .aspectRatio(1, contentMode: .fit)
    .accessibilityHidden(true)
  }

  private static func disc(at center: CGPoint, radius: CGFloat) -> CGRect {
    CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
  }

  private static func paintSphere(
    _ context: GraphicsContext, at center: CGPoint, radius: CGFloat, colors: [Color]
  ) {
    let light = colors[0]
    let middle = colors[1]
    let shade = colors[2]
    let ball = Path(ellipseIn: disc(at: center, radius: radius))

    /// One layer of light. Positions and lengths are in units of the radius.
    func wash(_ x: CGFloat, _ y: CGFloat, _ reach: CGFloat, _ stops: [Gradient.Stop]) {
      context.fill(
        ball,
        with: .radialGradient(
          Gradient(stops: stops),
          center: CGPoint(x: center.x + x * radius, y: center.y + y * radius),
          startRadius: 0, endRadius: reach * radius))
    }
    func stop(_ color: Color, _ opacity: Double, _ location: CGFloat) -> Gradient.Stop {
      Gradient.Stop(color: color.opacity(opacity), location: location)
    }

    wash(-0.55, -0.60, 2.1, [stop(light, 1, 0), stop(middle, 1, 0.52), stop(shade, 1, 0.96)])
    wash(0.66, 0.56, 1.30, [stop(shade, 1, 0), stop(shade, 0.6, 0.42), stop(shade, 0, 1)])
    wash(-0.86, 0.52, 1.10, [stop(light, 0.85, 0), stop(light, 0, 1)])
    // A ribbon of light: a ring so large that only a part of it crosses the sphere.
    wash(
      1.25, -1.05, 1.95,
      [
        stop(.white, 0, 0.62), stop(.white, 0.34, 0.80), stop(.white, 0.06, 0.90),
        stop(.white, 0, 1),
      ])
    // The edge falls off into the shadow, which turns the disc into a ball.
    wash(-0.16, -0.20, 1.24, [stop(.black, 0, 0.66), stop(.black, 0.22, 1)])
    wash(
      -0.44, -0.56, 0.78,
      [stop(.white, 0.62, 0), stop(.white, 0.22, 0.42), stop(.white, 0, 1)])
  }

  private static func paintShade(
    _ context: GraphicsContext, at center: CGPoint, radius: CGFloat
  ) {
    context.fill(
      Path(ellipseIn: disc(at: center, radius: radius)),
      with: .radialGradient(
        Gradient(colors: [.white, .white.opacity(0.35)]),
        center: CGPoint(x: center.x - radius * 0.4, y: center.y - radius * 0.5),
        startRadius: 0, endRadius: radius * 1.8))
  }
}
