import AppIntents
import fc_native

/// An agent, as Siri and Shortcuts know it.
@available(iOS 16.0, *)
struct AgentEntity: AppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Agent"
  static let defaultQuery = AgentQuery()

  let id: String
  let name: String

  /// Where it runs, when there is more than one machine.
  let place: String?

  init(_ agent: Directory.Agent) {
    id = agent.id
    name = agent.name
    place = agent.subtitle
  }

  var displayRepresentation: DisplayRepresentation {
    guard let place else { return DisplayRepresentation(title: "\(name)") }
    return DisplayRepresentation(title: "\(name)", subtitle: "\(place)")
  }
}

@available(iOS 16.0, *)
struct AgentQuery: EntityStringQuery {
  func entities(for identifiers: [String]) -> [AgentEntity] {
    Directory.current.agents.filter { identifiers.contains($0.id) }.map(AgentEntity.init)
  }

  func suggestedEntities() -> [AgentEntity] {
    Directory.current.agents.map(AgentEntity.init)
  }

  func entities(matching text: String) -> [AgentEntity] {
    Directory.current.agents.filter { $0.name.sounds(like: text) }.map(AgentEntity.init)
  }
}

extension String {
  /// Siri writes down what it heard, without the accents and capitals of the real name.
  func sounds(like heard: String) -> Bool {
    range(of: heard, options: [.caseInsensitive, .diacriticInsensitive]) != nil
  }
}
