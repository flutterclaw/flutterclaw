import UIKit

@MainActor
enum SettingsPage {
  /// iOS has one page per app, with a page of its own for notifications. Everything else an app may
  /// ask for (Live Activities, Local Network, Background App Refresh) is a switch on the first.
  static func open(_ page: NativeSettingsPage) throws {
    let address: String
    switch page {
    case .wifi, .bluetooth, .location, .display, .sound, .screenLock, .aboveOthers:
      throw NativeError(
        code: "unsupported", message: "iOS opens only the page of the app", details: nil)
    case .app, .notifications, .battery, .liveUpdates, .localNetwork: break
    }
    if page == .notifications, #available(iOS 16.0, *) {
      address = UIApplication.openNotificationSettingsURLString
    } else {
      address = UIApplication.openSettingsURLString
    }
    guard let url = URL(string: address) else { return }
    UIApplication.shared.open(url)
  }
}
