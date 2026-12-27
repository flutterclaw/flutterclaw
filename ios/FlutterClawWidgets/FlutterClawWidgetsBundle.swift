import SwiftUI
import WidgetKit

/// Picks what the running system can show. A bundle cannot hold controls behind a version check, so
/// there is one bundle for each generation.
@main
enum WidgetsLauncher {
  @MainActor
  static func main() {
    if #available(iOS 26.0, *) {
      WidgetsWithClock.main()
    } else if #available(iOS 18.0, *) {
      WidgetsWithControls.main()
    } else {
      Widgets.main()
    }
  }
}

private struct Widgets: WidgetBundle {
  var body: some Widget {
    RunLiveActivity()
    TodayWidget()
  }
}

@available(iOS 18.0, *)
private struct WidgetsWithControls: WidgetBundle {
  var body: some Widget {
    RunLiveActivity()
    TodayWidget()
    AskControl()
    TalkControl()
  }
}

@available(iOS 26.0, *)
private struct WidgetsWithClock: WidgetBundle {
  var body: some Widget {
    RunLiveActivity()
    TodayWidget()
    ClockLiveActivity()
    AskControl()
    TalkControl()
  }
}
