import Foundation
import WidgetKit

/// Writes what the extensions and the system offer outside of the app.
@MainActor
enum Extensions {
  static func update(_ state: NativeWidgetState) throws {
    let snapshot = WidgetSnapshot(state)
    // Every reload costs a part of the small daily budget of the widget.
    guard snapshot != WidgetSnapshot.file.read() else { return }
    try WidgetSnapshot.file.write(snapshot)
    WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.widgetKind)
  }

  static func update(agents: [NativeAgentEntry], routines: [NativeRoutineEntry]) throws {
    let directory = Directory(
      agents: agents.map {
        Directory.Agent(
          id: $0.id, name: $0.name, subtitle: $0.subtitle, orb: $0.orbColors.map(UInt32.init(argb:))
        )
      },
      routines: routines.map {
        Directory.Routine(id: $0.id, name: $0.name, agentId: $0.agentId)
      }
    )
    let old = Directory.current
    guard directory != old else { return }
    try Directory.file.write(directory)
    ShareSuggestions.update(directory.agents, instead: old.agents)
    NotificationCenter.default.post(name: FcNative.directoryDidChange, object: nil)
  }
}

extension WidgetSnapshot {
  init(_ state: NativeWidgetState) {
    var next: NextRoutine?
    if let name = state.nextRoutine, let at = state.nextRoutineAtMillis {
      next = NextRoutine(name: name, at: Date(millis: at))
    }
    self.init(
      title: state.title,
      line: state.line,
      waiting: Int(state.waiting),
      nextRoutine: next,
      askLabel: state.askLabel,
      talkLabel: state.talkLabel,
      orb: state.orbColors.map(UInt32.init(argb:)),
      accent: Tint(light: UInt32(argb: state.accent.light), dark: UInt32(argb: state.accent.dark)),
      attention: Tint(
        light: UInt32(argb: state.attention.light), dark: UInt32(argb: state.attention.dark))
    )
  }
}

extension UInt32 {
  /// Dart sends a color as a number of 64 bits.
  init(argb: Int64) { self.init(truncatingIfNeeded: argb) }
}

extension Date {
  init(millis: Int64) { self.init(timeIntervalSince1970: Double(millis) / 1000) }

  var millis: Int64 { Int64((timeIntervalSince1970 * 1000).rounded()) }
}
