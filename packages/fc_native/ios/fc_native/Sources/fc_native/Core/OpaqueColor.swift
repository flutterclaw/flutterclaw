import UIKit

extension UIColor {
  /// A color of the app. They come without transparency.
  convenience init(argb: UInt32) {
    func part(_ shift: UInt32) -> CGFloat { CGFloat((argb >> shift) & 0xff) / 255 }
    self.init(red: part(16), green: part(8), blue: part(0), alpha: 1)
  }
}
