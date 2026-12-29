import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// A shell in which MCP servers run that are written in the test. It knows the
/// few scripts of the runtime by their words.
final class ProgramShell implements ShellExecutor {
  @override
  bool isReady = true;

  /// Programs that `command -v` finds.
  final Set<String> installed = {'npx'};

  /// What `apk add` brings, or null when it fails.
  Set<String>? packages = {'npx', 'uvx', 'git'};
  final List<ShellCommand> commands = [];
  final List<ShellOwner> forgotten = [];

  /// Every life of a program, in order.
  final List<ProgramRun> runs = [];

  /// Decides how the next programs behave.
  void Function(ProgramRun run, JsonMap message) onMessage = ProgramRun.answer;
  void Function(ProgramRun run)? onStart;
  String log = '';

  Iterable<ShellCommand> get installs =>
      commands.where((command) => command.command.contains('apk add'));

  Iterable<ProgramRun> get alive => runs.where((run) => !run.isOver);

  @override
  Future<void> forget(ShellOwner owner) async => forgotten.add(owner);

  @override
  Future<ShellResult> run(
    ShellCommand command, {
    required CancelToken cancel,
    void Function(List<int> chunk)? onOutput,
  }) async {
    commands.add(command);
    final script = command.command;
    ShellResult result(int code, [String text = '']) =>
        ShellResult(output: utf8.encode(text), exitCode: code);
    if (script.startsWith('command -v')) {
      final asked = RegExp("-- '([^']+)'").allMatches(script);
      return result(
        asked.every((match) => installed.contains(match[1])) ? 0 : 1,
      );
    }
    if (script.contains('apk add')) {
      final brought = packages;
      if (brought == null) return result(1);
      installed.addAll(brought);
      return result(0);
    }
    if (script.startsWith('tail')) return result(0, log);
    final run = ProgramRun._(this, command, onOutput!);
    runs.add(run);
    command.typed!.listen(run._read, onDone: () => run.end(0));
    cancel.onCancel((_) => run.end(130));
    onStart?.call(run);
    return result(await run._end.future);
  }
}

final class ProgramRun {
  ProgramRun._(this.shell, this.command, this._onOutput);

  final ProgramShell shell;
  final ShellCommand command;
  final void Function(List<int> chunk) _onOutput;
  final Completer<int> _end = Completer();
  final StringBuffer _open = StringBuffer();

  /// What it was sent.
  final List<JsonMap> seen = [];

  bool get isOver => _end.isCompleted;

  Iterable<JsonMap> of(String method) =>
      seen.where((message) => message['method'] == method);

  void _read(List<int> chunk) {
    _open.write(utf8.decode(chunk));
    final lines = '$_open'.split('\n');
    _open
      ..clear()
      ..write(lines.removeLast());
    for (final line in lines) {
      final message = tryDecodeJsonObject(line)!;
      seen.add(message);
      shell.onMessage(this, message);
    }
  }

  void end(int code) {
    if (!isOver) _end.complete(code);
  }

  void write(String text) {
    if (!isOver) _onOutput(utf8.encode(text));
  }

  void send(JsonMap message) =>
      write('${jsonEncode({'jsonrpc': '2.0', ...message})}\n');

  /// A server with a tool that repeats what it is given.
  static void answer(ProgramRun run, JsonMap message) {
    final result = switch (message['method']) {
      'initialize' => {
        'protocolVersion': '2024-11-05',
        'capabilities': {'tools': <String, Object?>{}},
        'serverInfo': {'name': 'fake'},
      },
      'tools/list' => {
        'tools': [
          {
            'name': 'echo',
            'description': 'Repeats',
            'inputSchema': {'type': 'object'},
          },
        ],
      },
      'tools/call' => {
        'content': [
          {
            'type': 'text',
            'text': jsonEncode(message.object('params')!['arguments']),
          },
        ],
      },
      _ => null,
    };
    if (result != null) run.send({'id': message['id'], 'result': result});
  }
}
