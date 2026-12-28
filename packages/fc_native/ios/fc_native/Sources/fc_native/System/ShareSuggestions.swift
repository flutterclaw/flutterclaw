import Intents

/// Lets the share sheet offer agents next to people.
///
/// The system learns from messages the user sent, so each agent is made known with an empty one.
enum ShareSuggestions {
  /// The sheet shows a handful at most.
  private static var limit: Int { 4 }

  static func update(_ agents: [Directory.Agent], instead old: [Directory.Agent]) {
    let agents = agents.prefix(limit)
    let known = old.prefix(limit)
    let gone = Set(old.map(\.id)).subtracting(agents.map(\.id))
    for id in gone {
      INInteraction.delete(with: id) { error in
        if let error { Log.system.error("Cannot forget an agent: \(error)") }
      }
    }
    for agent in agents where !known.contains(agent) {
      let interaction = INInteraction(
        intent: AgentMessage.outgoing(to: agent), response: nil)
      interaction.direction = .outgoing
      interaction.groupIdentifier = agent.id
      interaction.donate { error in
        if let error { Log.system.error("Cannot suggest an agent: \(error)") }
      }
    }
  }
}
