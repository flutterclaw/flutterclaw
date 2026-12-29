import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:meta/meta.dart';

import '../isolate/remote.dart';
import '../isolate/remote_work.dart';

/// The end of a command; its output went before.
@immutable
final class _ShellEnd {
  const _ShellEnd(this.exitCode, {required this.wasTruncated});

  final int exitCode;
  final bool wasTruncated;
}

/// The system is set up.
final class _SetUpEnd {
  const _SetUpEnd();
}

/// The shell of the phone, for an agent that works in another isolate.
final class RemoteShell implements SetUpShell {
  RemoteShell(this._host);

  final Remote<HostServices> _host;

  @override
  bool isReady = false;

  @override
  Future<ShellResult> run(
    ShellCommand command, {
    required CancelToken cancel,
    void Function(List<int> chunk)? onOutput,
  }) async {
    final output = _Tail(command.maxOutputBytes);
    final typed = command.typed;
    StreamSubscription<List<int>>? typing;
    try {
      final end = await outcomeOf<_ShellEnd>(
        // A stream cannot travel. What it says is sent after it.
        _host.watch(_execute(command.typing(null), typed != null)),
        cancel: cancel,
        onProgress: (event) {
          if (event is SendPort) {
            typing = typed!.listen(
              (chunk) => event.send(Uint8List.fromList(chunk)),
              onDone: () => event.send(null),
            );
            return;
          }
          final chunk = event as Uint8List;
          output.add(chunk);
          onOutput?.call(chunk);
        },
      );
      return ShellResult(
        output: output.takeBytes(),
        exitCode: end.exitCode,
        wasTruncated: end.wasTruncated || output.wasCut,
      );
    } on CancelledException {
      return ShellResult(
        output: output.takeBytes(),
        exitCode: 130,
        wasTruncated: output.wasCut,
      );
    } finally {
      unawaited(typing?.cancel());
    }
  }

  @override
  ShellSetup? setup;

  @override
  Future<void> setUp({
    required CancelToken cancel,
    void Function(double done)? onProgress,
  }) async {
    await outcomeOf<_SetUpEnd>(
      _host.watch(_setUp),
      cancel: cancel,
      onProgress: (done) => onProgress?.call(done as double),
    );
    // The news of it may come after this.
    isReady = true;
    setup = null;
  }

  static Stream<Object> _setUp(HostServices host) =>
      cancellable((cancel, emit) async {
        final shell = host.shell;
        if (shell is! SetUpShell) {
          throw const ShellSetupFailure(ShellSetupProblem.unsupported);
        }
        await shell.setUp(cancel: cancel, onProgress: emit);
        emit(const _SetUpEnd());
      });

  @override
  Future<void> forget(ShellOwner owner) =>
      _host.run((host) async => host.shell?.forget(owner));

  static Stream<Object> Function(HostServices host) _execute(
    ShellCommand command,
    bool isTyped,
  ) =>
      (host) => cancellable((cancel, emit) async {
        final shell = host.shell;
        if (shell == null) throw StateError('There is no shell here');
        // Takes what is typed, null when there will be no more.
        final input = isTyped ? ReceivePort('fc.shell.input') : null;
        if (input != null) emit(input.sendPort);
        var isStreaming = false;
        try {
          final result = await shell.run(
            input == null
                ? command
                : command.typing(
                    input.takeWhile((chunk) => chunk != null).cast<Uint8List>(),
                  ),
            cancel: cancel,
            onOutput: (chunk) {
              isStreaming = true;
              emit(Uint8List.fromList(chunk));
            },
          );
          if (!isStreaming && result.output.isNotEmpty) {
            emit(Uint8List.fromList(result.output));
          }
          emit(_ShellEnd(result.exitCode, wasTruncated: result.wasTruncated));
        } finally {
          input?.close();
        }
      });
}

/// The last bytes of an output.
final class _Tail {
  _Tail(this._limit);

  final int _limit;
  final List<Uint8List> _chunks = [];
  int _length = 0;
  bool wasCut = false;

  void add(Uint8List chunk) {
    _chunks.add(chunk);
    _length += chunk.length;
    while (_length - _chunks.first.length >= _limit) {
      _length -= _chunks.removeAt(0).length;
      wasCut = true;
    }
  }

  Uint8List takeBytes() {
    final all = BytesBuilder(copy: false);
    _chunks.forEach(all.add);
    final bytes = all.takeBytes();
    if (bytes.length <= _limit) return bytes;
    wasCut = true;
    return Uint8List.sublistView(bytes, bytes.length - _limit);
  }
}
