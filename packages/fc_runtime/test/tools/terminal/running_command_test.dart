import 'dart:async';
import 'dart:convert';

import 'package:fc_runtime/src/tools/terminal/running_commands.dart';

import '../support/tool_fixture.dart';

/// Asks, and goes on when it has an answer or its input ends.
final class _Asking implements ShellExecutor {
  @override
  Future<void> forget(ShellOwner owner) async {}

  ShellCommand? command;

  /// What it does instead.
  Future<void> Function(void Function(String text) say)? onRun;
  final List<String> answers = [];

  @override
  bool get isReady => true;

  @override
  Future<ShellResult> run(
    ShellCommand command, {
    required CancelToken cancel,
    void Function(List<int> chunk)? onOutput,
  }) async {
    this.command = command;
    final output = <int>[];
    void say(String text) {
      output.addAll(utf8.encode(text));
      onOutput?.call(utf8.encode(text));
    }

    if (onRun case final run?) {
      await run(say);
      return ShellResult(output: output, exitCode: 0);
    }
    say('Continue? [y/N] ');
    final typed = command.typed;
    if (typed != null) {
      await cancel
          .race(
            typed.map(utf8.decode).forEach((text) {
              answers.add(text);
              say('got ${text.trim()}\n');
            }),
          )
          .catchError((Object _) {});
    }
    return ShellResult(output: output, exitCode: cancel.isCancelled ? 130 : 0);
  }
}

void main() {
  late ToolFixture fixture;
  late _Asking shell;
  late String session;

  setUp(() {
    shell = _Asking();
    fixture = ToolFixture.create(host: FakeHost(shell: shell));
    session = fixture.session();
  });

  RunningCommands commands() => fixture.kernel.foreground;

  Future<ToolResult> terminal(
    JsonMap arguments, {
    Principal by = Principal.owner,
    CancelToken? cancel,
  }) => fixture.call('terminal', {
    'command': 'apk del git',
    ...arguments,
  }, CallOptions(sessionId: session, by: by, cancel: cancel));

  Future<RunningCommand> running(bool Function(RunningCommand) until) async {
    while (true) {
      final found = commands().inSession(session).where(until).firstOrNull;
      if (found != null) return found;
      await commands().changes.first;
    }
  }

  test('a command has no input unless it is interactive', () async {
    final result = await terminal({});
    expect(shell.command!.typed, isNull);
    expect(shell.command!.timeout, const Duration(seconds: 180));
    expect(result.text, startsWith('Continue? [y/N]\n[It asked something'));
    expect(commands().inSession(session), isEmpty);
  });

  test('what a command prints is seen, and not at any pace', () async {
    final end = Completer<void>();
    shell.onRun = (say) async {
      for (var line = 0; line < 500; line++) {
        say('line $line\n');
      }
      await end.future;
    };
    var changes = 0;
    final following = commands().changes.listen((_) => changes++);
    final result = terminal({});
    final last = await running((run) => run.output.endsWith('line 499\n'));
    expect(last.takesInput, isFalse);
    expect(changes, lessThan(10));
    end.complete();
    expect((await result).text, contains('line 499'));
    await following.cancel();
  });

  test('the user answers what a command asks', () async {
    final result = terminal({'interactive': true});
    final asked = await running((run) => run.output.isNotEmpty);
    expect(asked.command, 'apk del git');
    expect(asked.takesInput, isTrue);
    expect(asked.output, 'Continue? [y/N] ');
    expect(shell.command!.timeout, const Duration(seconds: 600));
    expect(commands().type(asked.id, 'y\n'), isTrue);
    final answered = await running((run) => run.output.contains('got'));
    expect(answered.output, 'Continue? [y/N] got y\n');
    commands().endInput(asked.id);
    expect(commands().type(asked.id, 'more'), isFalse);
    expect(
      (await result).text,
      'Continue? [y/N] got y\n[The user typed into the command.]',
    );
    expect(shell.answers, ['y\n']);
    expect(commands().inSession(session), isEmpty);
    expect(commands().type(asked.id, 'late'), isFalse);
  });

  test('one command is stopped, and the answer goes on', () async {
    final turn = CancelToken();
    final result = terminal({'interactive': true}, cancel: turn);
    final asked = await running((run) => true);
    commands().stop(asked.id);
    final ended = await result;
    expect(ended.isError, isTrue);
    expect(ended.text, contains('[The user stopped the command.'));
    expect(ended.text, isNot(contains('Exit code')));
    expect(ended.summary, 'Stopped by you');
    expect(turn.isCancelled, isFalse);
  });

  test('stopping the answer stops its command', () async {
    final turn = CancelToken();
    final result = terminal({'interactive': true}, cancel: turn);
    final expectation = expectLater(result, throwsA(isA<CancelledException>()));
    await running((run) => true);
    turn.cancel();
    await expectation;
    while (commands().inSession(session).isNotEmpty) {
      await commands().changes.first;
    }
  });

  test('nobody who is not in the app can be asked to type', () async {
    const writer = Principal(id: 'telegram:1', surface: Surface.directMessage);
    final result = await terminal({'interactive': true}, by: writer);
    expect(shell.command!.typed, isNull);
    expect(shell.command!.timeout, const Duration(seconds: 180));
    expect(result.text, contains('[Nobody could type into it'));
  });

  test('a conversation sees its own commands only', () async {
    final other = fixture.session();
    final result = terminal({'interactive': true});
    final asked = await running((run) => true);
    expect(commands().inSession(other), isEmpty);
    commands().endInput(asked.id);
    await result;
  });
}
