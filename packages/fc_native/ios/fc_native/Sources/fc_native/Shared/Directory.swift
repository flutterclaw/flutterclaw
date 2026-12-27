import Foundation

/// The agents and routines that the share sheet, Siri and Shortcuts can offer.
public struct Directory: Codable, Hashable, Sendable {
  public struct Agent: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String

    /// Where it runs, when there is more than one machine.
    public var subtitle: String?

    /// Three ARGB colors.
    public var orb: [UInt32]

    public init(id: String, name: String, subtitle: String?, orb: [UInt32]) {
      self.id = id
      self.name = name
      self.subtitle = subtitle
      self.orb = orb
    }
  }

  public struct Routine: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var agentId: String?

    public init(id: String, name: String, agentId: String?) {
      self.id = id
      self.name = name
      self.agentId = agentId
    }
  }

  /// The first one is the default.
  public var agents: [Agent]
  public var routines: [Routine]

  public init(agents: [Agent] = [], routines: [Routine] = []) {
    self.agents = agents
    self.routines = routines
  }

  public static let file = SharedFile<Directory>("directory.json")

  /// Empty until the app wrote it for the first time.
  public static var current: Directory { file.read() ?? Directory() }
}
