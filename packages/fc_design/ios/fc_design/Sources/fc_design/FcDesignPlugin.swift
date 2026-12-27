import Flutter
import UIKit

/// The system's side of the design system, once per engine: bars, dialogs, glass, settings.
public final class FcDesignPlugin: NSObject, FlutterPlugin {
  /// The name under which the generated registrant registers it.
  static let name = "FcDesignPlugin"

  @MainActor private var bars: ChromeBars?
  @MainActor private var settings: SystemSettings?
  @MainActor private var dialogs: SystemDialogs?

  public static func register(with registrar: FlutterPluginRegistrar) {
    let plugin = FcDesignPlugin()
    // The container of the window finds it by this, and the engine says when it ends.
    registrar.publish(plugin)
    nonisolated(unsafe) let registrar = registrar
    MainActor.assumeIsolated { plugin.start(registrar) }
  }

  @MainActor
  private func start(_ registrar: FlutterPluginRegistrar) {
    let messenger = registrar.messenger()
    let settings = SystemSettings(messenger)
    let bars = ChromeBars(messenger)
    settings.hasBars = { [weak bars] in bars?.isAttached ?? false }
    self.settings = settings
    self.bars = bars
    dialogs = SystemDialogs(messenger)
    if #available(iOS 26.0, *) {
      registrar.register(
        GlassViewFactory(), withId: "ai.flutterclaw/design/glass",
        // It takes no touches, so there is nothing to hold back.
        gestureRecognizersBlockingPolicy:
          FlutterPlatformViewGestureRecognizersBlockingPolicyDoNotBlockGesture)
    }
  }

  @MainActor
  func attach(to container: FcChromeController) {
    bars?.attach(to: container)
    dialogs?.container = container
    settings?.attach(to: container)
  }

  @MainActor
  func windowDidResize() { bars?.windowDidResize() }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    MainActor.assumeIsolated {
      bars?.detach()
      settings?.detach()
      bars = nil
      settings = nil
      dialogs = nil
    }
  }
}
