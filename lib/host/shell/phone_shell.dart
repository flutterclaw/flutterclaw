import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart' show CancelToken, randomHex;
import 'package:fc_native/fc_native.dart'
    show
        NativeErrorCode,
        NativeException,
        NativeSandbox,
        SandboxCommand,
        SandboxMount;
import 'package:fc_runtime/fc_runtime.dart'
    show ShellCommand, ShellExecutor, ShellOwner, ShellResult;
import 'package:logging/logging.dart';

import '../host_failure.dart';
import 'sandbox_watch.dart';

final Logger _log = Logger('host.shell');

/// Runs the commands of agents in the Linux system of the phone.
///
/// The native side enforces the time limit and the size of the output, and
/// answers with the exit codes the contract asks for: 124, 130, and 126 or 127
/// for what could not start.
final class PhoneShell implements ShellExecutor {
  PhoneShell(this._watch, {this._patience = const Duration(seconds: 5)});

  /// The native side keeps no more.
  static const int _mostOutput = 16 << 20;
  static const int _cancelled = 130;

  /// Far longer than any command may take, and still a number that Java can
  /// add to the time of day.
  static const int _mostMillis = 7 * 24 * 60 * 60 * 1000;

  final SandboxWatch _watch;

  /// How long a cancelled command has to go away. Whoever cancelled does not
  /// wait for a process that hangs in the kernel.
  final Duration _patience;
  final String _run = randomHex(4);
  int _count = 0;

  NativeSandbox get _sandbox => _watch.sandbox;

  @override
  bool get isReady => _watch.isUsable;

  @override
  Future<ShellResult> run(
    ShellCommand command, {
    required CancelToken cancel,
    void Function(List<int> chunk)? onOutput,
  }) async {
    if (cancel.isCancelled) return _cutOff(const []);
    final id = 'sh-$_run-${++_count}';
    final output = _Stream(
      onOutput,
      command.maxOutputBytes.clamp(1, _mostOutput),
    );
    if (onOutput != null) _watch.read(id, output.add);
    final givenUp = Completer<ShellResult>();
    Timer? patience;
    final stopListening = cancel.onCancel((_) {
      unawaited(_stop(id));
      patience = Timer(_patience, () {
        _log.warning('A cancelled command does not end');
        givenUp.complete(_cutOff(output.kept));
      });
    });
    StreamSubscription<List<int>>? typing;
    try {
      final result = _execute(id, command, output);
      // Whichever comes second is of no interest any more.
      result.ignore();
      // The command is on its way, so what is typed cannot overtake it.
      typing = command.typed?.listen(
        (bytes) => unawaited(_type(id, bytes)),
        onDone: () => unawaited(_type(id, null)),
      );
      return await Future.any([result, givenUp.future]);
    } on NativeException catch (error, stack) {
      if (error.code == NativeErrorCode.missing) unawaited(_watch.refresh());
      Error.throwWithStackTrace(HostFailure.of(error), stack);
    } finally {
      unawaited(typing?.cancel());
      patience?.cancel();
      stopListening();
      _watch.stopReading(id);
    }
  }

  /// Ends everything that [owner] runs, also in the background, and deletes its
  /// home and its temporary files. Can be repeated when it failed.
  Future<void> forget(ShellOwner owner) => _sandbox.forget(owner.name);

  Future<ShellResult> _execute(
    String id,
    ShellCommand command,
    _Stream output,
  ) async {
    final workspace = command.workspace;
    final result = await _sandbox.run(
      SandboxCommand(
        id: id,
        owner: command.owner.name,
        command: command.command,
        workingDirectory:
            command.workingDirectory ??
            (workspace == null ? null : ShellExecutor.workspacePath),
        environment: command.environment,
        mounts: [
          if (workspace != null)
            SandboxMount(
              hostPath: workspace,
              guestPath: ShellExecutor.workspacePath,
            ),
        ],
        stdin: switch (command.stdin) {
          null => null,
          final Uint8List bytes => bytes,
          final bytes => Uint8List.fromList(bytes),
        },
        timeoutMillis: command.timeout.inMilliseconds.clamp(1, _mostMillis),
        isLogin: command.isLoginShell,
        maxOutputBytes: command.maxOutputBytes.clamp(1, _mostOutput),
        streamsOutput: output.isWanted,
        keepsInputOpen: command.typed != null,
      ),
    );
    if (output.isWanted) {
      // The answer takes a shorter way than the output and can overtake the
      // last of it. An answer to a call made now comes after both.
      await _stop(id);
      output.finish(result.output, isWhole: !result.wasTruncated);
    }
    return ShellResult(
      output: result.output,
      exitCode: result.exitCode,
      wasTruncated: result.wasTruncated,
    );
  }

  /// Passes on what was typed; null ends the input.
  Future<void> _type(String id, List<int>? bytes) async {
    try {
      await (bytes == null
          ? _sandbox.closeInput(id)
          : _sandbox.write(id, Uint8List.fromList(bytes)));
    } on NativeException catch (error) {
      _log.warning('Typed input did not reach a command: ${error.code.name}');
    }
  }

  /// Does nothing when the command is over.
  Future<void> _stop(String id) async {
    try {
      await _sandbox.cancel(id);
    } on NativeException catch (error) {
      _log.warning('A command could not be stopped: $error');
    }
  }

  static ShellResult _cutOff(List<int> output) =>
      ShellResult(output: output, exitCode: _cancelled);
}

/// The output of a command on its way to whoever watches it.
final class _Stream {
  _Stream(this._onOutput, this._limit);

  final void Function(List<int> chunk)? _onOutput;
  final int _limit;
  final BytesBuilder _seen = BytesBuilder(copy: false);
  int _count = 0;

  bool get isWanted => _onOutput != null;

  /// The end of what was seen, for a command that never answers.
  Uint8List get kept {
    final bytes = _seen.toBytes();
    return Uint8List.sublistView(bytes, max(0, bytes.length - _limit));
  }

  void add(List<int> chunk) {
    _count += chunk.length;
    _seen.add(chunk);
    if (_seen.length > 2 * _limit) {
      final rest = kept;
      _seen
        ..clear()
        ..add(rest);
    }
    _onOutput?.call(chunk);
  }

  /// Hands on what did not arrive on the way. When the beginning of [output] was
  /// cut off, nobody can tell what that is.
  void finish(Uint8List output, {required bool isWhole}) {
    if (isWhole && _count < output.length) {
      add(Uint8List.sublistView(output, _count));
    }
  }
}
