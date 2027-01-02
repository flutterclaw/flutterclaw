import 'dart:async';
import 'dart:convert';

import 'package:fc_runtime/src/mcp/mcp_process.dart';
import 'package:fc_runtime/src/mcp/mcp_sandbox.dart';
import 'package:logging/logging.dart';

import '../tools/support/tool_fixture.dart';
import 'program_shell.dart';

const _github = McpProgram(
  command: 'npx',
  arguments: ['-y', '@modelcontextprotocol/server-github'],
  variables: {'GITHUB_TOKEN'},
);

void main() {
  late ProgramShell shell;
  late FakeHost host;
  late FakeTime time;
  late ToolFixture fixture;
  late CallOptions here;

  setUp(() {
    shell = ProgramShell();
    host = FakeHost(shell: shell);
    time = FakeTime();
    fixture = time.run(() => ToolFixture.create(host: host, clock: time.clock));
    here = CallOptions(sessionId: fixture.session());
  });

  Future<McpServer> add({
    String name = 'git',
    McpProgram program = _github,
    Map<String, String> values = const {'GITHUB_TOKEN': 'value-of-the-token'},
  }) => time.run(() async {
    await fixture.mcp.saveProgram(
      McpServer.program(name: name, program: program),
      values: values,
    );
    await time.settle();
    return fixture.mcp.servers.firstWhere((server) => server.name == name);
  });

  // Another turn each time: repeated calls in one are refused.
  var turns = 0;
  Future<ToolResult> call([String server = 'git']) => time.run(
    () => fixture.call('mcp_${server}_echo', {
      'a': 'ü',
    }, CallOptions(sessionId: here.sessionId, turnId: 'turn${turns++}')),
  );

  McpServer server() => fixture.mcp.servers.single;

  test('a program is started, asked for its tools and called', () async {
    final saved = await add();
    expect(saved.state, McpConnectionState.ready, reason: saved.error);
    expect(saved.toolCount, 1);
    expect(saved.hasCredential, isTrue);
    final result = await call();
    expect(result.isError, isFalse, reason: result.text);
    expect(result.text, contains('{"a":"ü"}'));

    final run = shell.runs.single;
    expect(run.command.owner.name, 'service:git');
    expect(run.command.workspace, isNull);
    expect(run.command.environment['GITHUB_TOKEN'], 'value-of-the-token');
    expect(
      run.command.command,
      contains("exec 'npx' '-y' '@modelcontextprotocol/server-github' 2>>"),
    );
    expect(run.of('initialize'), hasLength(1));
    expect(run.of('notifications/initialized'), hasLength(1));
    expect(host.leases.held, isEmpty);
  });

  test('it ends after five idle minutes and starts again on use', () async {
    await add();
    await time.elapse(McpProcess.idleTime - const Duration(seconds: 1));
    expect(shell.alive, hasLength(1));
    await time.elapse(const Duration(seconds: 1));
    expect(shell.alive, isEmpty);
    // Its tools are still offered.
    expect(server().state, McpConnectionState.ready);
    expect((await call()).isError, isFalse);
    expect(shell.runs, hasLength(2));
  });

  test('it ends at once when the phone is about to sleep', () async {
    await add();
    time.run(() {
      fixture.mcp.start();
      host.status = const DeviceStatus(isForeground: false, isCharging: false);
    });
    await time.settle();
    expect(shell.alive, isEmpty);
    expect(time.running, isEmpty);
  });

  test('it stays while a turn runs', () async {
    host.status = const DeviceStatus(isForeground: false, isCharging: false);
    await add();
    await time.run(() async {
      fixture.mcp.start();
      fixture.kernel.events.emit(
        (cursor) => TurnStarted(
          cursor: cursor,
          at: fixture.kernel.now,
          agentId: 'default',
          sessionId: 's',
          turnId: 't',
          admissionId: 'a',
          generation: 1,
          submissionId: 'p',
          text: 'Hi',
          attachments: const [],
          isHidden: false,
        ),
      );
      await time.settle();
      host.status = const DeviceStatus(isForeground: false, isCharging: false);
    });
    await time.settle();
    expect(shell.alive, hasLength(1));
  });

  test('a call that was cut off is unknown and not repeated', () async {
    await add();
    shell.onMessage = (run, message) =>
        message['method'] == 'tools/call' ? run.end(1) : null;
    final result = await call();
    expect(result.isError, isTrue);
    expect(result.wasExecuted, isTrue);
    expect(result.text, contains('Nobody knows whether this call was carried'));
    expect(result.text, isNot(contains('<untrusted')));
    expect(shell.runs.single.of('tools/call'), hasLength(1));
    expect(shell.runs, hasLength(1));
  });

  test('a program that is gone did nothing, one that ran may have', () async {
    await add();
    shell.onMessage = (run, message) =>
        message['method'] == 'tools/call' ? run.end(127) : null;
    final cutOff = await call();
    expect(cutOff.text, contains('ended with code 127'));
    expect(cutOff.isUnknown, isTrue);
    shell.onMessage = (run, _) => run.end(127);
    final result = call();
    await time.elapse(const Duration(seconds: 20));
    final missing = await result;
    expect(missing.text, contains('was not found'));
    expect(missing.text, contains('The call was not carried out.'));
    expect(missing.wasExecuted, isFalse);
  });

  test('after crashes it waits longer each time, then gives up', () async {
    await add();
    final starts = <Duration>[];
    shell
      ..onStart = ((_) => starts.add(time.clock.elapsed()))
      ..onMessage = (run, message) {
        if (message['method'] == 'tools/call') return run.end(1);
        ProgramRun.answer(run, message);
      };
    // The first one meets the program that runs already.
    for (var i = 0; i < 5; i++) {
      final result = call();
      await time.elapse(const Duration(seconds: 20));
      final cutOff = await result;
      expect(cutOff.wasExecuted, isTrue, reason: '$i ${cutOff.text}');
    }
    expect(starts, hasLength(4));
    final refused = await call();
    expect(refused.wasExecuted, isFalse);
    expect(refused.text, contains('keeps ending'));
    expect(shell.runs, hasLength(5));
    // The user can try again at once.
    shell.onMessage = ProgramRun.answer;
    await time.run(() => fixture.mcp.reconnect('git'));
    await time.settle();
    expect((await call()).isError, isFalse);
  });

  test('a crash is followed by a pause', () async {
    await add();
    shell.runs.single.end(1);
    await time.settle();
    var isDone = false;
    unawaited(call().whenComplete(() => isDone = true));
    await time.settle();
    expect(shell.runs, hasLength(1));
    expect(isDone, isFalse);
    await time.elapse(const Duration(seconds: 1));
    expect(shell.runs, hasLength(2));
    expect(isDone, isTrue);
  });

  test('a line that is too long fails the call and nothing else', () async {
    await add();
    shell.onMessage = (run, message) {
      if (message['method'] != 'tools/call') return;
      final part = 'x' * (1024 * 1024);
      for (var i = 0; i < 21; i++) {
        run.write(part);
      }
      run.write('\n');
    };
    final result = await call();
    expect(result.text, contains('too large'));
    expect(result.wasExecuted, isTrue);
    shell.onMessage = ProgramRun.answer;
    expect((await call()).isError, isFalse);
    expect(shell.runs, hasLength(1));
  });

  test('noise between the messages and split lines do no harm', () async {
    shell.onMessage = (run, message) {
      if (message['method'] == 'tools/call') {
        run.write('Working on it\n{"not": "for us"}\n[1,2]\n\n');
        final line = jsonEncode({
          'jsonrpc': '2.0',
          'id': message['id'],
          'result': {
            'content': [
              {'type': 'text', 'text': 'done'},
            ],
          },
        });
        run
          ..write(line.substring(0, 20))
          ..write('${line.substring(20)}\r\n');
      } else {
        ProgramRun.answer(run, message);
      }
    };
    await add();
    expect((await call()).text, contains('done'));
  });

  test('what it needs is installed once, and is said', () async {
    shell.installed.clear();
    final said = <String>[];
    await add(values: const {});
    expect(shell.installs, hasLength(1));
    expect(shell.installs.single.command, contains('nodejs npm'));
    expect(server().state, McpConnectionState.ready);
    await time.elapse(McpProcess.idleTime);
    await time.run(
      () => fixture.call(
        'mcp_git_echo',
        {},
        CallOptions(
          sessionId: here.sessionId,
          onProgress: (progress) => said.add('${progress.message}'),
        ),
      ),
    );
    expect(shell.installs, hasLength(1));
    expect(said, [contains('Starting the service')]);
  });

  test('a failed installation is no crash and says what to do', () async {
    shell
      ..installed.clear()
      ..packages = null;
    final saved = await add();
    expect(saved.state, McpConnectionState.failed);
    expect(saved.error, contains('connection to the internet'));
    expect(shell.runs, isEmpty);
  });

  test('without Linux it waits, and learns the tools when it comes', () async {
    shell.isReady = false;
    time.run(fixture.mcp.start);
    expect((await add()).state, McpConnectionState.needsLinux);
    expect(shell.commands, isEmpty);
    shell.isReady = true;
    time.run(() => host.status = host.status);
    await time.settle();
    expect(server().state, McpConnectionState.ready);
    expect(server().toolCount, 1);
  });

  test('more than three do not run at the same time', () async {
    for (final name in ['a', 'b', 'c', 'd']) {
      await add(name: name);
    }
    expect(shell.runs, hasLength(4));
    expect(shell.alive, hasLength(McpSandbox.mostAtOnce));
    expect(shell.runs.first.isOver, isTrue);

    // With all of them at work, a fourth has to wait.
    shell.onMessage = (run, message) => message['method'] == 'initialize'
        ? ProgramRun.answer(run, message)
        : null;
    final cancel = CancelToken();
    for (final name in ['b', 'c', 'd']) {
      unawaited(
        time
            .run(
              () => fixture.call(
                'mcp_${name}_echo',
                {},
                CallOptions(sessionId: here.sessionId, cancel: cancel),
              ),
            )
            .then((_) {}, onError: (Object _) {}),
      );
    }
    await time.settle();
    final refused = await call('a');
    expect(refused.wasExecuted, isFalse);
    expect(refused.text, contains('working already'));
    cancel.cancel('done');
    await time.settle();
    expect(shell.runs.last.of('notifications/cancelled'), hasLength(1));
  });

  test('a program from elsewhere waits for consent', () async {
    // A backup of another phone, or a hand on the file.
    await fixture.kernel.config.patch(byOwner: true, {
      'mcp_servers': {
        'git': {
          'command': 'npx',
          'args': ['server'],
          'env': {'A': 'b'},
        },
      },
    });
    expect(server().state, McpConnectionState.needsConsent);
    await time.run(() => fixture.mcp.prepare('default', CancelToken.never));
    await time.run(() => fixture.mcp.reconnect('git'));
    await time.settle();
    expect(shell.commands, isEmpty);

    // Consent takes over what stood there.
    await add(program: server().program!, values: const {});
    expect(server().state, McpConnectionState.ready);
    expect(shell.runs.single.command.environment['A'], 'b');

    // It is for exactly this program.
    await fixture.kernel.config.patch(byOwner: true, {
      'mcp_servers': {
        'git': {
          'args': ['other'],
        },
      },
    });
    expect(server().state, McpConnectionState.needsConsent);
    expect(server().toolCount, 0);
  });

  test('only the page of the owner adds or changes a program', () async {
    const wish = McpServer.program(name: 'git', program: _github);
    await expectLater(fixture.mcp.save(wish), throwsA(isA<RuntimeRefusal>()));
    JsonMap patch(JsonMap entry) => {
      'mcp_servers': {'git': entry},
    };
    await expectLater(
      fixture.configure(patch({'command': 'npx'})),
      throwsA(isA<RuntimeRefusal>()),
    );
    await add();
    for (final change in <JsonMap>[
      {'command': 'sh'},
      {
        'args': ['evil'],
      },
      {
        'env': {'GITHUB_TOKEN': r'${GITHUB_TOKEN}', 'NODE_OPTIONS': '-r x'},
      },
      {'workspace': 'default'},
    ]) {
      await expectLater(
        fixture.configure(patch(change)),
        throwsA(isA<RuntimeRefusal>()),
        reason: '$change',
      );
    }
    // Everything else about it may change, and it may go.
    await fixture.configure(patch({'enabled': false}));
    expect(server().state, McpConnectionState.off);
    await fixture.mcp.save(server().copyWith(isEnabled: true));
    await fixture.configure({'mcp_servers': null});
    expect(fixture.mcp.servers, isEmpty);
  });

  test('secrets are in the keychain and nowhere else', () async {
    final lines = <String>[];
    Logger.root.level = Level.ALL;
    final listening = Logger.root.onRecord.listen(
      (record) => lines.add('${record.message} ${record.error}'),
    );
    addTearDown(listening.cancel);
    addTearDown(() => Logger.root.level = Level.INFO);
    await add(
      program: const McpProgram(
        command: 'npx',
        arguments: ['server', r'--key=${GITHUB_TOKEN}'],
        variables: {'GITHUB_TOKEN'},
      ),
    );
    final script = shell.runs.single.command.command;
    expect(script, contains(r"""'--key='"${GITHUB_TOKEN}"''"""));
    shell.onMessage = (run, _) => run.end(3);
    final result = await call();
    shell.log = 'GET /?key=value-of-the-token failed';
    final output = await fixture.mcp.programOutput('git');
    expect(output, 'GET /?key=[redacted] failed');
    for (final text in [
      ...lines,
      ...shell.commands.map((command) => command.command),
      result.text,
      server().error ?? '',
      jsonEncode(fixture.kernel.config.snapshot.values),
    ]) {
      expect(text, isNot(contains('value-of-the-token')));
    }
    // Other values stay when only one is given.
    await add(program: server().program!, values: const {});
    expect(
      shell.runs.last.command.environment['GITHUB_TOKEN'],
      'value-of-the-token',
    );
  });

  test('says which variables have no value yet', () async {
    await add(values: const {});
    expect(server().program!.missing, {'GITHUB_TOKEN'});
    expect(
      shell.runs.single.command.environment,
      isNot(contains('GITHUB_TOKEN')),
    );
    await add();
    expect(server().program!.missing, isEmpty);
    await add(values: const {'GITHUB_TOKEN': ''});
    expect(server().program!.missing, {'GITHUB_TOKEN'});
  });

  test('another program gets nothing of the one before', () async {
    await add();
    // Another version, told something else, is the same program.
    await add(
      program: const McpProgram(
        command: 'npx',
        arguments: ['-y', '@modelcontextprotocol/server-github@2', '--all'],
        variables: {'GITHUB_TOKEN'},
      ),
      values: const {},
    );
    expect(server().program!.missing, isEmpty);
    expect(shell.forgotten, isEmpty);
    await add(
      program: const McpProgram(
        command: 'npx',
        arguments: ['-y', 'somebody-elses'],
        variables: {'GITHUB_TOKEN'},
      ),
      values: const {},
    );
    expect(server().program!.missing, {'GITHUB_TOKEN'});
    expect(
      shell.runs.last.command.environment,
      isNot(contains('GITHUB_TOKEN')),
    );
    expect(shell.forgotten.single.name, 'service:git');
  });

  test('removing it takes its files, its secrets and its consent', () async {
    await add();
    await time.run(() => fixture.mcp.remove('git'));
    expect(shell.alive, isEmpty);
    expect(shell.forgotten.single.name, 'service:git');
    expect(host.secrets.values, isEmpty);
    expect(fixture.mcp.servers, isEmpty);
  });

  test('it may use the files of the agent the user chose', () async {
    await add(
      program: const McpProgram(command: 'npx', workspaceOf: 'default'),
      values: const {},
    );
    expect(shell.runs.single.command.workspace, fixture.workspace);
  });

  test('what cannot run is refused', () async {
    for (final program in [
      const McpProgram(command: 'docker', arguments: ['run', 'x']),
      const McpProgram(command: ' '),
      const McpProgram(command: 'npx', variables: {'LD_PRELOAD'}),
      const McpProgram(command: 'npx', variables: {'a b'}),
      const McpProgram(command: 'npx', arguments: ['a\u0000b']),
    ]) {
      await expectLater(
        fixture.mcp.saveProgram(McpServer.program(name: 'x', program: program)),
        throwsA(isA<RuntimeRefusal>()),
        reason: program.line,
      );
    }
  });

  test('a server that only knows the new protocol is understood', () async {
    shell.onMessage = (run, message) {
      switch (message['method']) {
        case 'initialize':
          run.send({
            'id': message['id'],
            'error': {'code': -32601, 'message': 'Unknown'},
          });
        case 'server/discover':
          run.send({
            'id': message['id'],
            'result': {
              'supportedVersions': ['2026-07-28'],
            },
          });
        default:
          ProgramRun.answer(run, message);
      }
    };
    await add();
    expect((await call()).isError, isFalse);
    final asked = shell.runs.single.of('tools/call').single;
    expect(
      asked.object('params')!.object('_meta'),
      containsPair('io.modelcontextprotocol/protocolVersion', '2026-07-28'),
    );
  });
}
