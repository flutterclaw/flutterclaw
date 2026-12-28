import CryptoKit
import Foundation
import UserNotifications

/// The buttons of a notice, which iOS wants to know under a name before the notice is shown.
///
/// The name is made from the content, so that equal sets of buttons share one category and a notice
/// that waits on the lock screen keeps its buttons when another set is added.
struct NoticeCategory {
  /// Tells our categories from those of plugins.
  static let prefix = "fc."

  /// Begins the names of buttons that only open the app.
  static let opening = "open."

  let identifier: String
  private let buttons: [NoticeButton]
  private let hiddenText: String

  init(_ notice: NoticeSpec) {
    buttons = notice.buttons
    hiddenText = notice.hiddenText
    var parts = [notice.hiddenText]
    for button in notice.buttons {
      parts += [
        button.id, button.label, button.isDestructive ? "1" : "0", button.needsUnlock ? "1" : "0",
        button.replyHint ?? "\u{0}", button.opensApp ? "1" : "0",
      ]
    }
    let digest = SHA256.hash(data: Data(parts.joined(separator: "\u{1}").utf8))
    identifier = Self.prefix + digest.prefix(12).map { String(format: "%02x", $0) }.joined()
  }

  var category: UNNotificationCategory {
    UNNotificationCategory(
      identifier: identifier,
      actions: buttons.map(Self.action),
      intentIdentifiers: [],
      hiddenPreviewsBodyPlaceholder: hiddenText,
      options: []
    )
  }

  private static func action(_ button: NoticeButton) -> UNNotificationAction {
    if button.opensApp {
      return UNNotificationAction(
        identifier: opening + button.id, title: button.label, options: .foreground)
    }
    // Otherwise never `.foreground`: answering must not interrupt what the user does. The app is
    // woken and finishes the work in the background.
    var options: UNNotificationActionOptions = []
    if button.isDestructive { options.insert(.destructive) }
    if button.needsUnlock { options.insert(.authenticationRequired) }
    guard let hint = button.replyHint else {
      return UNNotificationAction(identifier: button.id, title: button.label, options: options)
    }
    return UNTextInputNotificationAction(
      identifier: button.id,
      title: button.label,
      options: options,
      textInputButtonTitle: button.label,
      textInputPlaceholder: hint
    )
  }
}
