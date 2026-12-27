import SwiftUI
import WidgetKit

/// The word and the symbol of a run at one moment. A color never says it alone.
struct RunLook {
  let symbol: String
  let word: LocalizedStringResource

  /// - Parameter isStale: the app has not told anything for a while. Either iOS suspended it or the
  ///   connection to the machine is gone, so nobody knows whether the agent still works.
  init(_ state: RunState, isStale: Bool) {
    switch state.phase {
    case .working where isStale:
      symbol = "arrow.clockwise"
      word = "Open to update"
    case .working:
      symbol = "ellipsis"
      word = "Working"
    case .needsYou:
      symbol = "exclamationmark.bubble.fill"
      word = "Needs you"
    case .done:
      symbol = "checkmark.circle.fill"
      word = "Done"
    case .failed:
      symbol = "exclamationmark.triangle.fill"
      word = "Failed"
    }
  }
}

/// The symbol and the word next to each other.
struct RunStatus: View {
  let state: RunState
  let isStale: Bool

  var body: some View {
    let look = RunLook(state, isStale: isStale)
    Label {
      Text(look.word)
    } icon: {
      Image(systemName: look.symbol)
    }
    .font(.subheadline.weight(.semibold))
    .labelStyle(.titleAndIcon)
    .tinted(state.tint)
    .lineLimit(1)
  }
}

extension ActivityContext {
  /// Opens the chat of the run.
  var link: URL {
    OpenLink(.run(id: attributes.runId, payload: state.payload), agentId: attributes.agentId)
      .url(key: attributes.linkKey)
  }
}
