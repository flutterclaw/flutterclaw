import Flutter
import UIKit

/// Makes the glass below the composer, the one platform view of the app.
@available(iOS 26.0, *)
final class GlassViewFactory: NSObject, FlutterPlatformViewFactory {
  func createArgsCodec() -> any FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?
  ) -> any FlutterPlatformView {
    let radius = Payload(args).number("radius") ?? 28
    return MainActor.assumeIsolated { GlassPlatformView(frame: frame, radius: radius) }
  }
}

@available(iOS 26.0, *)
@MainActor
private final class GlassPlatformView: NSObject, @preconcurrency FlutterPlatformView {
  private let glass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))

  init(frame: CGRect, radius: CGFloat) {
    super.init()
    glass.frame = frame
    glass.isUserInteractionEnabled = false
    glass.accessibilityElementsHidden = true
    // Corners of the effect itself: clipping by Flutter would put a mask over the glass.
    glass.cornerConfiguration = .corners(radius: .fixed(radius))
  }

  func view() -> UIView { glass }
}
