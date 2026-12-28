/// The notices that are on their way to the system. Showing one takes a while, in which the user may
/// have answered in the app, or the text may have changed.
struct NoticeQueue {
  enum Fate {
    /// Nothing happened in the meantime.
    case current
    /// The same notice is being shown again.
    case replaced
    case dismissed
  }

  private var latest: [String: (call: Int, threadId: String?)] = [:]
  private var calls = 0

  /// Gives the number of this call.
  mutating func begin(_ id: String, threadId: String?) -> Int {
    calls += 1
    latest[id] = (calls, threadId)
    return calls
  }

  func fate(of id: String, _ call: Int) -> Fate {
    guard let current = latest[id] else { return .dismissed }
    return current.call == call ? .current : .replaced
  }

  mutating func end(_ id: String, _ call: Int) {
    if latest[id]?.call == call { latest[id] = nil }
  }

  mutating func dismiss(_ id: String) { latest[id] = nil }

  mutating func dismissThread(_ threadId: String) {
    latest = latest.filter { $0.value.threadId != threadId }
  }
}
