import AppIntents
import fc_native

/// A routine, as Siri and Shortcuts know it.
@available(iOS 16.0, *)
struct RoutineEntity: AppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Routine"
  static let defaultQuery = RoutineQuery()

  let id: String
  let name: String

  init(_ routine: Directory.Routine) {
    id = routine.id
    name = routine.name
  }

  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

@available(iOS 16.0, *)
struct RoutineQuery: EntityStringQuery {
  func entities(for identifiers: [String]) -> [RoutineEntity] {
    Directory.current.routines.filter { identifiers.contains($0.id) }.map(RoutineEntity.init)
  }

  func suggestedEntities() -> [RoutineEntity] {
    Directory.current.routines.map(RoutineEntity.init)
  }

  func entities(matching text: String) -> [RoutineEntity] {
    Directory.current.routines.filter { $0.name.sounds(like: text) }.map(RoutineEntity.init)
  }
}
