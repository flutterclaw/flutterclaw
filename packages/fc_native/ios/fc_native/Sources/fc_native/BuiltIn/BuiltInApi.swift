import Flutter

/// The contract for the model of the system. See `BuiltIn`.
@MainActor
final class BuiltInApi: @preconcurrency BuiltInHostApi {
  private let builtIn: BuiltIn

  init(_ builtIn: BuiltIn) {
    self.builtIn = builtIn
  }

  func status() async -> BuiltInStatus { builtIn.status() }

  func events() -> AsyncThrowingStream<any BuiltInEvent, any Error> { builtIn.events.stream() }

  func answer(request: BuiltInRequest) { builtIn.answer(request) }

  func cancel(id: String) { builtIn.cancel(id) }

  func openModelAbility() -> OpenModelAbility { builtIn.openModels.ability() }

  func closeOpenModel() async { await builtIn.openModels.close() }

  /// iOS gets the model by itself as soon as the user turns Apple Intelligence on.
  func download() async throws {
    throw NativeError(
      code: "unsupported", message: "The user turns Apple Intelligence on in Settings", details: nil)
  }
}
