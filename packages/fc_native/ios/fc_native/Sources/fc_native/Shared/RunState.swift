import Foundation

/// Everything about a run that can change while the lock screen shows it.
public struct RunState: Codable, Hashable, Sendable {
  public enum Phase: String, Codable, Sendable {
    case working, needsYou, done, failed

    /// No run, but the agents of the phone, which answer while the app is not on the screen.
    case answering

    public var isOver: Bool { self == .done || self == .failed }
  }

  public struct Button: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var isDestructive: Bool
    public var needsUnlock: Bool

    /// A Live Activity has no text fields, so a button that asks for text opens the chat.
    public var opensApp: Bool

    public init(
      id: String, label: String, isDestructive: Bool, needsUnlock: Bool, opensApp: Bool
    ) {
      self.id = id
      self.label = label
      self.isDestructive = isDestructive
      self.needsUnlock = needsUnlock
      self.opensApp = opensApp
    }
  }

  /// The buttons of `answering` that open the app to write or to talk to the agent.
  public static var askId: String { "ask" }
  public static var talkId: String { "talk" }

  public var title: String

  /// What happens now, or the question while `phase` is needsYou.
  public var step: String
  public var phase: Phase
  public var startedAt: Date

  /// Set when `phase` is over.
  public var endedAt: Date?

  /// Set together, when the agent follows a list of tasks.
  public var stepsDone: Int?
  public var stepsTotal: Int?
  public var buttons: [Button]

  /// For the word and the symbol of `phase`.
  public var tint: Tint

  /// Comes back with every event about this run. For `answering` it is the agent, or empty.
  public var payload: String

  /// Three ARGB colors, where the agent can become another one. Otherwise nil: those of
  /// `RunAttributes` stay.
  public var orb: [UInt32]?

  public init(
    title: String,
    step: String,
    phase: Phase,
    startedAt: Date,
    endedAt: Date?,
    stepsDone: Int?,
    stepsTotal: Int?,
    buttons: [Button],
    tint: Tint,
    payload: String,
    orb: [UInt32]? = nil
  ) {
    self.title = title
    self.step = step
    self.phase = phase
    self.startedAt = startedAt
    self.endedAt = endedAt
    self.stepsDone = stepsDone
    self.stepsTotal = stepsTotal
    self.buttons = buttons
    self.tint = tint
    self.payload = payload
    self.orb = orb
  }

  /// From 0 to 1, or nil when the length of the work is not known.
  public var fraction: Double? {
    guard let stepsDone, let stepsTotal, stepsTotal > 0 else { return nil }
    return min(1, max(0, Double(stepsDone) / Double(stepsTotal)))
  }
}
