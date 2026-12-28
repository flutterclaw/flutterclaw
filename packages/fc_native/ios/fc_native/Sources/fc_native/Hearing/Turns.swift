/// Lets recordings wait for each other, because the system refuses a second one, and gives up those
/// that nobody waits for any more.
@MainActor
final class Turns {
  @MainActor
  final class Turn {
    let path: String
    private(set) var isOver = false

    /// Stops what is going on for this turn.
    var onEnd: (() -> Void)?

    private let continuation: CheckedContinuation<String?, Never>

    fileprivate init(_ path: String, _ continuation: CheckedContinuation<String?, Never>) {
      self.path = path
      self.continuation = continuation
    }

    fileprivate func end(with text: String?) {
      guard !isOver else { return }
      isOver = true
      continuation.resume(returning: text)
      onEnd?()
      onEnd = nil
    }
  }

  private var turns: [Turn] = []
  private var last: Task<Void, Never>?

  /// The answer of `work`, which starts when everybody before is done. Nil after `cancel`, at once.
  func take(
    _ path: String, _ work: @escaping @MainActor (Turn) async -> String?
  ) async -> String? {
    await withCheckedContinuation { continuation in
      let turn = Turn(path, continuation)
      let before = last
      turns.append(turn)
      last = Task { [weak self] in
        await before?.value
        if !turn.isOver { turn.end(with: await work(turn)) }
        self?.turns.removeAll { $0 === turn }
      }
    }
  }

  func cancel(_ path: String) {
    for turn in turns where turn.path == path { turn.end(with: nil) }
  }

  func cancelAll() {
    for turn in turns { turn.end(with: nil) }
  }
}
