import SwiftUI

extension Color {
  init(argb: UInt32) {
    self.init(
      .sRGB,
      red: Double(argb >> 16 & 0xFF) / 255,
      green: Double(argb >> 8 & 0xFF) / 255,
      blue: Double(argb & 0xFF) / 255,
      opacity: Double(argb >> 24 & 0xFF) / 255
    )
  }
}

extension Tint {
  func color(on scheme: ColorScheme) -> Color {
    Color(argb: scheme == .dark ? dark : light)
  }
}

/// Paints symbols and words in a color that came with the state, for the surface they are on.
struct Tinted: ViewModifier {
  @Environment(\.colorScheme) private var scheme

  let tint: Tint

  func body(content: Content) -> some View {
    content.foregroundStyle(tint.color(on: scheme))
  }
}

extension View {
  func tinted(_ tint: Tint) -> some View { modifier(Tinted(tint: tint)) }
}
