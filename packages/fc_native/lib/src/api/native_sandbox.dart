import '../sandbox.g.dart';
import 'native_exception.dart';
import 'shared_events.dart';

/// The Linux system in which agents run commands. Only the `full` build for
/// Android has it.
abstract interface class NativeSandbox {
  /// Broadcast: the progress of an installation, changes of the state, and the
  /// output of commands.
  Stream<SandboxEvent> get events;

  Future<SandboxStatus> status();

  /// Completes when it is ready, which takes a minute or more. Continues a
  /// download that was interrupted.
  Future<void> install();

  Future<void> cancelInstall();

  Future<void> remove();

  Future<SandboxResult> run(SandboxCommand command);

  Future<void> cancel(String commandId);

  /// Ends every command that can see [directory], also what it left running in
  /// the background.
  Future<void> stopCommandsIn(String directory);
}

final class PlatformSandbox implements NativeSandbox {
  PlatformSandbox([SandboxHostApi? api]) : _api = api ?? SandboxHostApi();

  final SandboxHostApi _api;
  late final _events = SharedEvents(_api.events);

  @override
  Stream<SandboxEvent> get events => _events.stream;

  @override
  Future<SandboxStatus> status() => calling(
    _api.status,
    absent: () => SandboxStatus(
      phase: SandboxPhase.unsupported,
      bytesOnDisk: 0,
      downloadBytes: 0,
      backgroundJobs: 0,
    ),
  );

  @override
  Future<void> install() => calling(_api.install);

  @override
  Future<void> cancelInstall() => wishing(_api.cancelInstall);

  @override
  Future<void> remove() => calling(_api.remove);

  @override
  Future<SandboxResult> run(SandboxCommand command) =>
      calling(() => _api.run(command));

  @override
  Future<void> cancel(String commandId) =>
      wishing(() => _api.cancel(commandId));

  @override
  Future<void> stopCommandsIn(String directory) =>
      wishing(() => _api.stopCommandsIn(directory));
}
