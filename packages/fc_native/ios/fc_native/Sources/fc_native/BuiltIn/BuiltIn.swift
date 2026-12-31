import Foundation

/// The model of the system.
@MainActor
protocol BuiltInModel {
  func status() -> BuiltInStatus

  /// Hands each new piece of text to `say`, and returns when the answer is complete. Fails with a
  /// `BuiltInTrouble`, or with an error that nobody knows.
  func answer(_ request: BuiltInRequest, say: @MainActor (String) -> Void) async throws
    -> BuiltInAnswered
}

struct BuiltInTrouble: Error {
  let failure: BuiltInFailure
  let message: String
  var retryAfter: TimeInterval?
}

/// Answers with the model that iOS brings with it. Nothing is loaded and nothing runs until somebody
/// asks.
@MainActor
final class BuiltIn {
  let events = EventHub<any BuiltInEvent>()

  private let open: () -> (any BuiltInModel)?
  private lazy var model = open()
  private var answers: [String: Task<Void, Never>] = [:]

  init(open: @escaping () -> (any BuiltInModel)? = BuiltIn.ofThisPhone) {
    self.open = open
  }

  nonisolated static func ofThisPhone() -> (any BuiltInModel)? {
    #if canImport(FoundationModels)
      if #available(iOS 26.0, *) {
        return MainActor.assumeIsolated { AppleIntelligence() }
      }
    #endif
    return nil
  }

  func status() -> BuiltInStatus {
    model?.status() ?? BuiltInStatus(readiness: .none, contextWindow: 0, takesTools: false)
  }

  func answer(_ request: BuiltInRequest) {
    let id = request.id
    answers[id] = Task { [weak self, model] in
      let end: any BuiltInEvent
      do {
        guard let model else {
          throw BuiltInTrouble(failure: .unavailable, message: "This phone has no model")
        }
        end = try await model.answer(request) { text in
          guard !Task.isCancelled, !text.isEmpty else { return }
          self?.events.send(BuiltInText(id: id, text: text))
        }
      } catch let trouble as BuiltInTrouble {
        end = BuiltInFailed(
          id: id, failure: trouble.failure, message: trouble.message,
          retryAfterMs: trouble.retryAfter.map { Int64(max(0, $0) * 1000) })
      } catch {
        end = BuiltInFailed(id: id, failure: .failed, message: "\(type(of: error)): \(error)")
      }
      // Whoever called it off hears nothing more of it.
      guard !Task.isCancelled, let self else { return }
      self.answers[id] = nil
      self.events.send(end)
    }
  }

  func cancel(_ id: String) {
    answers.removeValue(forKey: id)?.cancel()
  }

  /// Dart is gone, and with it whoever waits.
  func stop() {
    for answer in answers.values { answer.cancel() }
    answers = [:]
  }
}
