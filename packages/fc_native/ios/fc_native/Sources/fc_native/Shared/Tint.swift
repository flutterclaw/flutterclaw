import Foundation

/// One color for light and one for dark surfaces. Colors always come from the app, so that the
/// extensions show the same as the app without a palette of their own.
public struct Tint: Codable, Hashable, Sendable {
  /// ARGB, like `dark`.
  public var light: UInt32
  public var dark: UInt32

  public init(light: UInt32, dark: UInt32) {
    self.light = light
    self.dark = dark
  }
}
