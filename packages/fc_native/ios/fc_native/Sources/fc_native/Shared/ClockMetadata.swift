import AlarmKit

/// What our alarms and timers carry for the countdown in the widget extension, which the system
/// finds by the name of this type.
@available(iOS 26.0, *)
public struct ClockMetadata: AlarmMetadata {
  public var label: String

  public init(label: String) {
    self.label = label
  }
}
