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

/// Answers with the model that iOS brings with it, or with an open one that the user has downloaded.
/// Nothing is loaded and nothing runs until somebody asks.
@MainActor
final class BuiltIn {
  let events = EventHub<any BuiltInEvent>()

  let openModels: OpenModels

  private let open: () -> (any BuiltInModel)?
  private lazy var model = open()
  private var answers: [String: Task<Void, Never>] = [:]

  init(
    open: @escaping () -> (any BuiltInModel)? = BuiltIn.ofThisPhone, openModels: OpenModels? = nil
  ) {
    self.open = open
    self.openModels = openModels ?? OpenModels()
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
    answers[id] = Task { [weak self, model, openModels] in
      let end: any BuiltInEvent
      do {
        let say: @MainActor (String) -> Void = { text in
          guard !Task.isCancelled, !text.isEmpty else { return }
          self?.events.send(BuiltInText(id: id, text: text))
        }
        if let open = request.openModel {
          end = try await openModels.answer(request, open, say: say)
        } else if let model {
          end = try await model.answer(request, say: say)
        } else {
          throw BuiltInTrouble(failure: .unavailable, message: "This phone has no model")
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
