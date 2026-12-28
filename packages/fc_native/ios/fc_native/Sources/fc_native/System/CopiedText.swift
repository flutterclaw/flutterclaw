import UIKit
import UniformTypeIdentifiers

/// Text of the app on the clipboard.
@MainActor
enum CopiedText {
  /// Long enough to change to another app and look for the right field there.
  private static var lifetime: TimeInterval { 10 * 60 }

  /// A secret does not go to the other devices of the user, and is not there for ever for the next
  /// app that asks for what was copied.
  static func put(
    _ text: String, isSecret: Bool, on board: UIPasteboard = .general, now: Date = Date()
  ) {
    board.setItems([[UTType.utf8PlainText.identifier: text]], options: options(isSecret, now: now))
  }

  static func options(_ isSecret: Bool, now: Date) -> [UIPasteboard.OptionsKey: Any] {
    guard isSecret else { return [:] }
    return [.localOnly: true, .expirationDate: now.addingTimeInterval(lifetime)]
  }
}
