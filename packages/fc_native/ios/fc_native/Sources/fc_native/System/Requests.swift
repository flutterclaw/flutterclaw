import Foundation

/// What Siri, Shortcuts or the Action button got back.
public struct NativeAnswer: Sendable {
  public enum Outcome: Sendable {
    /// The text is the result.
    case done

    /// The work goes on and will be in the chat. The text may be empty.
    case continues

    /// The text says why.
    case failed
  }

  public let outcome: Outcome
  public let text: String
}

/// Questions of the system that wait for an answer of Dart.
@MainActor
final class Requests {
  private struct Pending {
    let answer: OneAnswer<NativeAnswer>
    let limit: Task<Void, Never>
  }

  private let send: (NativeRequest) -> Void
  private var pending: [String: Pending] = [:]

  init(send: @escaping (NativeRequest) -> Void) {
    self.send = send
  }

  /// Never fails and never takes longer than `seconds`: after that the work goes on without anyone
  /// waiting for it.
  func ask(
    _ kind: NativeRequestKind, agentId: String?, routineId: String?, text: String, seconds: Int
  ) async -> NativeAnswer {
    let id = UUID().uuidString
    let answer = try? await withCheckedThrowingContinuation { continuation in
      let limit = Task { [weak self] in
        do {
          try await Task.sleep(nanoseconds: UInt64(max(1, seconds)) * 1_000_000_000)
        } catch {
          return
        }
        self?.finish(id, NativeAnswer(outcome: .continues, text: ""))
      }
      pending[id] = Pending(answer: OneAnswer(continuation), limit: limit)
      send(
        NativeRequest(
          id: id, kind: kind, agentId: agentId, routineId: routineId, text: text,
          secondsLeft: Int64(seconds)))
    }
    return answer ?? NativeAnswer(outcome: .continues, text: "")
  }

  func answer(_ id: String, _ outcome: NativeRequestOutcome, _ text: String) {
    switch outcome {
    case .done: finish(id, NativeAnswer(outcome: .done, text: text))
    case .continues: finish(id, NativeAnswer(outcome: .continues, text: text))
    case .failed: finish(id, NativeAnswer(outcome: .failed, text: text))
    }
  }

  private func finish(_ id: String, _ answer: NativeAnswer) {
    guard let request = pending.removeValue(forKey: id) else { return }
    request.limit.cancel()
    request.answer.succeed(answer)
  }
}
