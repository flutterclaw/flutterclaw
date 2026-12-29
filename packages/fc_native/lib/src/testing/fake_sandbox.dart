import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../api/native_exception.dart';
import '../api/native_sandbox.dart';
import '../sandbox.g.dart';
import 'fake_events.dart';

final class FakeSandbox implements NativeSandbox {
  final _events = FakeEvents<SandboxEvent>();
  final Map<String, Completer<SandboxResult>> _running = {};

  SandboxStatus state = statusOf(SandboxPhase.ready);

  /// Every command, in order.
  final List<SandboxCommand> commands = [];

  /// What was written to the input of each command, as text.
  final Map<String, String> typed = {};

  /// Commands whose input was ended.
  final Set<String> closed = {};

  /// Owners whose files were deleted, in order.
  final List<String> forgotten = [];

  /// What a command does. A command without an answer runs until it is
  /// cancelled.
  FutureOr<SandboxResult>? Function(SandboxCommand command) onRun = (_) =>
      result('');

  static SandboxResult result(String output, {int exitCode = 0}) =>
      SandboxResult(
        output: utf8.encode(output),
        exitCode: exitCode,
        wasTruncated: false,
      );

  static SandboxStatus statusOf(SandboxPhase phase) => SandboxStatus(
    phase: phase,
    version: phase == SandboxPhase.ready ? '3.22' : null,
    bytesOnDisk: phase == SandboxPhase.ready ? 60 << 20 : 0,
    downloadBytes: 25 << 20,
    backgroundJobs: 0,
  );

  void emit(SandboxEvent event) => _events.add(event);

  void _change(SandboxPhase phase) {
    state = statusOf(phase);
    emit(SandboxChanged(status: state));
  }

  @override
  Stream<SandboxEvent> get events => _events.stream;

  @override
  Future<SandboxStatus> status() async => state;

  @override
  Future<void> install() async {
    _change(SandboxPhase.installing);
    emit(SandboxInstallProgress(stage: 'download', done: 1, total: 1));
    _change(SandboxPhase.ready);
  }

  @override
  Future<void> cancelInstall() async {}

  @override
  Future<void> remove() async => _change(SandboxPhase.missing);

  @override
  Future<SandboxResult> run(SandboxCommand command) async {
    if (state.phase != SandboxPhase.ready &&
        state.phase != SandboxPhase.outdated) {
      throw const NativeException(NativeErrorCode.missing, 'Not installed');
    }
    if (command.command.contains('\u0000')) {
      throw const NativeException(NativeErrorCode.failed, 'NUL in a command');
    }
    commands.add(command);
    final answer = onRun(command);
    if (answer != null) return answer;
    final running = _running[command.id] = Completer();
    return running.future;
  }

  @override
  Future<void> cancel(String commandId) async =>
      _running.remove(commandId)?.complete(result('', exitCode: 130));

  @override
  Future<void> write(String commandId, Uint8List bytes) async =>
      typed[commandId] = '${typed[commandId] ?? ''}${utf8.decode(bytes)}';

  @override
  Future<void> closeInput(String commandId) async => closed.add(commandId);

  @override
  Future<void> forget(String owner) async {
    for (final command in commands) {
      if (command.owner == owner) await cancel(command.id);
    }
    forgotten.add(owner);
  }
}
