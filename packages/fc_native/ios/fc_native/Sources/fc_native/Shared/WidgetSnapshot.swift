import Foundation

/// What the widgets show, as the app wrote it last.
public struct WidgetSnapshot: Codable, Hashable, Sendable {
  public struct NextRoutine: Codable, Hashable, Sendable {
    public var name: String
    public var at: Date

    public init(name: String, at: Date) {
      self.name = name
      self.at = at
    }
  }

  public var title: String
  public var line: String

  /// How many things wait for an answer.
  public var waiting: Int
  public var nextRoutine: NextRoutine?
  public var askLabel: String
  public var talkLabel: String

  /// Three ARGB colors of the agent that the buttons talk to.
  public var orb: [UInt32]
  public var accent: Tint

  /// Used while something waits for an answer, and for nothing else.
  public var attention: Tint

  public init(
    title: String,
    line: String,
    waiting: Int,
    nextRoutine: NextRoutine?,
    askLabel: String,
    talkLabel: String,
    orb: [UInt32],
    accent: Tint,
    attention: Tint
  ) {
    self.title = title
    self.line = line
    self.waiting = waiting
    self.nextRoutine = nextRoutine
    self.askLabel = askLabel
    self.talkLabel = talkLabel
    self.orb = orb
    self.accent = accent
    self.attention = attention
  }

  public static let file = SharedFile<WidgetSnapshot>("widget.json")

  /// The kind of the home and lock screen widget, for WidgetCenter.
  public static let widgetKind = "ai.flutterclaw.today"
}
