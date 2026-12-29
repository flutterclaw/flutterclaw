import ActivityKit
import Foundation

/// What the plugin `live_activities` gave the activities of version 1. The system finds them by the
/// name of this type, so it must not change, and this app starts none.
@available(iOS 16.1, *)
struct LiveActivitiesAppAttributes: ActivityAttributes, Identifiable {
  struct ContentState: Codable, Hashable {
    var appGroupId: String
  }

  var id = UUID()
}

/// An activity outlives an update of the app and stays on the lock screen for up to twelve hours.
/// The widget that drew those of version 1 is gone.
@available(iOS 16.1, *)
enum RunsOfVersion1 {
  static func end() async {
    for activity in Activity<LiveActivitiesAppAttributes>.activities {
      await activity.end(dismissalPolicy: .immediate)
    }
  }
}
