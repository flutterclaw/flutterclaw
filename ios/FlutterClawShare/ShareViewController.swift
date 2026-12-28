import Intents
import SwiftUI
import UIKit

/// The sheet that opens when the user picks FlutterClaw in the share menu of another app.
///
/// The system starts it with little memory and little time, so it only copies what was shared into
/// the app group. The app sends it.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
  override func viewDidLoad() {
    super.viewDidLoad()
    // Set when the user picked an agent in the row of suggestions instead of the app.
    let suggestion = extensionContext?.intent as? INSendMessageIntent
    let model = ShareModel(
      items: ShareItems(extensionContext?.inputItems ?? []),
      agentId: suggestion?.recipients?.first?.customIdentifier,
      onClose: { [weak self] in self?.close(isSent: $0) }
    )
    // Otherwise a swipe takes away what is still on its way. Cancel does so on purpose.
    model.onPhase = { [weak self] in self?.isModalInPresentation = $0 == .sending }
    let host = UIHostingController(rootView: ShareView(model: model))
    addChild(host)
    host.view.frame = view.bounds
    host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(host.view)
    host.didMove(toParent: self)
  }

  private func close(isSent: Bool) {
    if isSent {
      extensionContext?.completeRequest(returningItems: nil)
    } else {
      extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
    }
  }
}
