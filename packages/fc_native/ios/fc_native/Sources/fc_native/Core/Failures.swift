import Foundation

extension NativeError {
  /// Dart only knows the codes of the contract, so an error of the system becomes `failed`.
  static func wrapping(_ error: any Error) -> NativeError {
    if let error = error as? NativeError { return error }
    return NativeError(code: "failed", message: error.localizedDescription, details: nil)
  }

  static func wrap<Value>(_ work: () throws -> Value) throws -> Value {
    do { return try work() } catch { throw wrapping(error) }
  }

  @MainActor
  static func wrap<Value: Sendable>(
    _ work: @MainActor () async throws -> Value
  ) async throws -> Value {
    do { return try await work() } catch { throw wrapping(error) }
  }
}
