import 'dart:async';
import 'dart:convert';

import 'package:fc_hermes/fc_hermes.dart';

/// A shell whose processes end when the test says so.
final class FakeShell implements DeviceShell {
  final List<ShellScript> scripts = [];
  final List<FakeProcess> processes = [];

  /// The profiles whose background work was ended; null for all.
  final List<String?> stopped = [];
  Exception? failure;

  /// What starting a script waits for.
  Completer<void>? gate;

  /// Lets every process end at once with this output.
  String? instantOutput;

  FakeProcess get last => processes.last;

  @override
  Future<ShellProcess> start(ShellScript script) async {
    if (failure case final Exception failure) throw failure;
    await gate?.future;
    scripts.add(script);
    final process = FakeProcess();
    processes.add(process);
    if (instantOutput case final String output) process.finish(0, output);
    return process;
  }

  @override
  Future<void> stopBackground({String? profile}) async => stopped.add(profile);
}

final class FakeProcess implements ShellProcess {
  final StreamController<List<int>> _output = StreamController();
  final Completer<int> _exit = Completer();
  int kills = 0;

  /// Somebody takes the output, so writing does not block.
  bool get isRead => _output.hasListener && !_output.isPaused;

  void write(String text) => _output.add(utf8.encode(text));

  void finish(int code, [String text = '']) {
    write(text);
    unawaited(_output.close());
    exitWithoutClosing(code);
  }

  /// Like a script that leaves a job behind which holds the pipe.
  void exitWithoutClosing(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  Stream<List<int>> get output => _output.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void kill() {
    kills++;
    exitWithoutClosing(1);
  }
}
