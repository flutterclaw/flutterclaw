import 'dart:async';

import '../support/tool_fixture.dart';

void main() {
  late ToolFixture fixture;
  late FakeShell shell;
  late String session;

  setUp(() {
    shell = FakeShell()
      ..isReady = false
      ..setup = const ShellSetup(
        downloadBytes: 31200000,
        installedBytes: 100000000,
      );
    fixture = ToolFixture.create(host: FakeHost(shell: shell));
    session = fixture.session();
  });

  Future<ToolResult> terminal(
    String command, {
    Principal by = Principal.owner,
    String turn = 'turn',
    CancelToken? cancel,
    void Function(ToolProgress progress)? onProgress,
  }) => fixture.call(
    'terminal',
    {'command': command},
    CallOptions(
      by: by,
      sessionId: session,
      turnId: turn,
      cancel: cancel,
      onProgress: onProgress,
    ),
  );

  test('the first command asks, sets Linux up and runs', () async {
    final told = <String?>[];
    shell.onSetUp = (_, onProgress) async {
      expect(shell.commands, isEmpty);
      onProgress!(0.4);
      onProgress(0.402);
    };
    final result = await terminal(
      'uname -a',
      by: ownerDm,
      onProgress: (progress) => told.add(progress.message),
    );
    expect(result.isError, isFalse, reason: result.text);
    final asked = fixture.gate.requests.single;
    expect(asked.action.action, 'uname -a');
    expect(
      asked.action.explanation,
      allOf(contains('Linux'), contains('31 MB'), contains('100 MB')),
    );
    expect(asked.choices, [ApprovalChoice.once, ApprovalChoice.deny]);
    expect(told, [
      'Setting up Linux: 0 %',
      'Setting up Linux: 40 %',
      'Linux is ready.',
    ]);
    expect(shell.commands.single.command, 'uname -a');
    await terminal('ls');
    expect(fixture.gate.requests, hasLength(1));
  });

  test('no mode and no earlier answer stands in for the yes', () async {
    fixture.agent = fixture.agent.copyWith(approvalMode: ApprovalMode.off);
    await fixture.configure({
      'approvals': {
        'tools': {'terminal': 'allow'},
      },
    });
    await terminal('ls');
    expect(fixture.gate.requests, hasLength(1));
  });

  test('a no counts for the turn, whatever the next command is', () async {
    fixture.gate.answer(ApprovalChoice.deny);
    expect((await terminal('ls')).wasExecuted, isFalse);
    expect((await terminal('uname')).text, contains('did not want'));
    expect(fixture.gate.requests, hasLength(1));
    expect(shell.setUps, 0);
    await terminal('ls', turn: 'next');
    expect(fixture.gate.requests, hasLength(2));
  });

  test('nobody but the owner starts it', () async {
    for (final by in [friendDm, peer, groupChat, routine]) {
      final result = await terminal('ls', by: by);
      expect(result.wasExecuted, isFalse, reason: by.id);
      expect(
        fixture.tools
            .toolsOf('default', by: by)
            .where((tool) => tool.descriptor.name == 'terminal')
            .any((tool) => tool.isEnabled),
        isFalse,
        reason: by.id,
      );
    }
    expect(fixture.gate.requests, isEmpty);
    expect(shell.setUps, 0);
  });

  test('one that goes on already is waited for without a question', () async {
    shell.setup = const ShellSetup(
      downloadBytes: 31200000,
      installedBytes: 100000000,
      isRunning: true,
    );
    final end = Completer<void>();
    shell.onSetUp = (_, _) => end.future;
    final result = terminal('ls', by: routine);
    await pumpEventQueue();
    expect(shell.commands, isEmpty);
    end.complete();
    expect((await result).isError, isFalse);
    expect(shell.commands, hasLength(1));
    expect(fixture.gate.requests, isEmpty);
  });

  test('what is in the way is said, and the command does not run', () async {
    for (final (problem, words) in [
      (ShellSetupProblem.offline, 'no network'),
      (ShellSetupProblem.noSpace, 'not enough free space'),
      (ShellSetupProblem.broken, 'could not be set up'),
    ]) {
      shell.onSetUp = (_, _) => throw ShellSetupFailure(problem);
      final result = await terminal('ls', turn: problem.name);
      expect(result.isError, isTrue);
      expect(result.text, contains(words));
      expect(result.summary, contains(words));
    }
    expect(shell.commands, isEmpty);
  });

  test('stopping the turn stops it', () async {
    final cancel = CancelToken();
    CancelToken? seen;
    shell.onSetUp = (cancel, _) {
      seen = cancel;
      return Completer<void>().future;
    };
    final result = terminal('ls', cancel: cancel);
    await pumpEventQueue();
    cancel.cancel();
    await expectLater(result, throwsA(isA<CancelledException>()));
    expect(seen!.isCancelled, isTrue);
  });
}
