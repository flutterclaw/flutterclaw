import MessageUI
import UIKit

/// Hands a message or a number to the apps of the system. The user sends or calls.
@MainActor
final class Composer: NSObject {
  func message(to recipients: [String], text: String) throws {
    guard MFMessageComposeViewController.canSendText() else {
      throw NativeError(
        code: "unsupported", message: "This device cannot send messages", details: nil)
    }
    guard UIApplication.shared.applicationState == .active,
      let presenter = ActiveWindow.topController
    else { throw Self.notOnScreen }
    let controller = MFMessageComposeViewController()
    controller.recipients = recipients
    controller.body = text
    controller.messageComposeDelegate = self
    presenter.present(controller, animated: true)
  }

  func dial(_ number: String) async throws {
    let digits = number.filter { $0.isNumber || "+*#,;".contains($0) }
    guard !digits.isEmpty,
      let path = digits.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed),
      let url = URL(string: "tel:\(path)")
    else { throw NativeError(code: "failed", message: "Not a phone number", details: nil) }
    guard UIApplication.shared.applicationState == .active else { throw Self.notOnScreen }
    guard await UIApplication.shared.open(url) else {
      throw NativeError(code: "unsupported", message: "This device cannot call", details: nil)
    }
  }

  private static var notOnScreen: NativeError {
    NativeError(code: "background", message: "The app is not on the screen", details: nil)
  }
}

extension Composer: @preconcurrency MFMessageComposeViewControllerDelegate {
  func messageComposeViewController(
    _ controller: MFMessageComposeViewController,
    didFinishWith result: MessageComposeResult
  ) {
    controller.dismiss(animated: true)
  }
}
