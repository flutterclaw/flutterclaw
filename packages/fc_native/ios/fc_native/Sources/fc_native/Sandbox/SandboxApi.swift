import Flutter

/// The contract for the Linux system. See `Sandbox`.
///
/// Dart sends what is typed and what is cancelled right behind the command. A command begins one step of
/// the main thread later than its message arrives, so the others wait for one as well.
@MainActor
final class SandboxApi: @preconcurrency SandboxHostApi {
  private let sandbox: Sandbox

  init(_ sandbox: Sandbox) {
    self.sandbox = sandbox
  }

  func events() -> AsyncThrowingStream<any SandboxEvent, any Error> { sandbox.events.stream() }

  func status() async -> SandboxStatus { sandbox.status() }

  func install() async throws { try await sandbox.install() }

  func cancelInstall() { sandbox.cancelInstall() }

  func remove() async throws { try await sandbox.remove() }

  func run(command: SandboxCommand) async throws -> SandboxResult { try await sandbox.run(command) }

  func cancel(commandId: String) {
    Task { sandbox.cancel(commandId) }
  }

  func write(commandId: String, bytes: FlutterStandardTypedData) {
    let bytes = bytes.data
    Task { sandbox.write(bytes, to: commandId) }
  }

  func closeInput(commandId: String) {
    Task { sandbox.write(nil, to: commandId) }
  }

  func forget(owner: String) async throws { try await sandbox.forget(owner) }
}
