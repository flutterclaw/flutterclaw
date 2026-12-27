import UIKit

/// A map that came from Dart. Absent and mistyped values read as the default, because a bar with one
/// item less is better than a crash.
struct Payload {
  private let map: [String: Any]

  init(_ arguments: Any?) { map = arguments as? [String: Any] ?? [:] }

  func string(_ key: String) -> String? { map[key] as? String }
  func bool(_ key: String, or fallback: Bool = false) -> Bool { map[key] as? Bool ?? fallback }
  func int(_ key: String) -> Int { (map[key] as? NSNumber)?.intValue ?? 0 }
  func number(_ key: String) -> CGFloat? {
    (map[key] as? NSNumber).map { CGFloat($0.doubleValue) }
  }
  func child(_ key: String) -> Payload? { (map[key] as? [String: Any]).map(Payload.init) }
  func children(_ key: String) -> [Payload] {
    (map[key] as? [Any] ?? []).map(Payload.init)
  }

  /// `[left, top, width, height]` in the coordinates of the Flutter view.
  func rect(_ key: String) -> CGRect? {
    guard let values = map[key] as? [NSNumber], values.count == 4 else { return nil }
    let sides = values.map { CGFloat($0.doubleValue) }
    return CGRect(x: sides[0], y: sides[1], width: sides[2], height: sides[3])
  }

  /// A color written as 0xAARRGGBB.
  func color(_ key: String) -> UIColor? {
    guard let number = map[key] as? NSNumber else { return nil }
    let argb = number.int64Value
    func part(_ shift: Int64) -> CGFloat { CGFloat((argb >> shift) & 0xFF) / 255 }
    return UIColor(red: part(16), green: part(8), blue: part(0), alpha: part(24))
  }
}
