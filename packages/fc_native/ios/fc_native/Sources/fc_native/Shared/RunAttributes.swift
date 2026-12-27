import ActivityKit

/// A run as a Live Activity. The system finds the view of the widget extension by the name of this
/// type, so both sides must compile this very file.
///
/// iOS 17, because answering from the lock screen needs buttons that run in the app.
@available(iOS 17.0, *)
public struct RunAttributes: ActivityAttributes {
  public typealias ContentState = RunState

  public var runId: String
  public var agentId: String
  public var agentName: String

  /// Three ARGB colors.
  public var orb: [UInt32]

  /// Lets the view open the chat of the run. See `OpenLink`.
  public var linkKey: String?

  public init(
    runId: String, agentId: String, agentName: String, orb: [UInt32], linkKey: String?
  ) {
    self.runId = runId
    self.agentId = agentId
    self.agentName = agentName
    self.orb = orb
    self.linkKey = linkKey
  }
}
